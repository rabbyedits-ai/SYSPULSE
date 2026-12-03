import Combine
import Darwin
import Foundation
import IOKit
import SystemConfiguration

enum ProcessSignalError: LocalizedError {
    case permissionDenied(pid: pid_t)
    case processNotFound(pid: pid_t)
    case failed(code: Int32)

    var errorDescription: String? {
        switch self {
        case .permissionDenied(let pid):
            return "Permission denied for PID \(pid). System or root-owned processes require elevated privileges."
        case .processNotFound(let pid):
            return "Process \(pid) is no longer running."
        case .failed(let code):
            return "Signal failed with errno \(code) (\(String(cString: strerror(code))))."
        }
    }
}

/// Native low-overhead telemetry collector using Mach, sysctl, IOKit, vm_statistics64, getifaddrs/NET_RT_IFLIST2, and libproc/ps.
@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    @Published private(set) var snapshot = TelemetrySnapshot()
    @Published private(set) var history: [TelemetrySample] = []
    @Published private(set) var cpuSparkline: [Double] = []
    @Published var isPaused: Bool = false

    /// Set true while the Dashboard popover or floating window is visible so process listing runs only when needed.
    var isDashboardVisible: Bool = false {
        didSet {
            if isDashboardVisible && !oldValue {
                triggerImmediateSample()
            }
        }
    }

    private let maxHistoryCount = 60
    private let maxSparklineCount = 24
    private let collector = TelemetryCollector()
    private let queue = DispatchQueue(label: "com.syspulse.telemetry", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var currentInterval: TimeInterval = 1.0
    private var cancellables = Set<AnyCancellable>()

    private init() {
        let theme = ThemeManager.shared
        currentInterval = theme.refreshInterval

        theme.$refreshInterval
            .removeDuplicates()
            .sink { [weak self] newInterval in
                self?.updateInterval(newInterval)
            }
            .store(in: &cancellables)

        theme.$hideReadOnlyDiskImages
            .dropFirst()
            .sink { [weak self] _ in
                self?.collector.invalidateVolumeCache()
                self?.triggerImmediateSample()
            }
            .store(in: &cancellables)

        startTimer()
        triggerImmediateSample()
    }

    func updateInterval(_ interval: TimeInterval) {
        currentInterval = max(0.25, interval)
        startTimer()
    }

    func togglePause() {
        isPaused.toggle()
        if !isPaused {
            triggerImmediateSample()
        }
    }

    func triggerImmediateSample() {
        let dashboardOpen = isDashboardVisible
        let theme = ThemeManager.shared
        let monitorOpen = dashboardOpen && theme.dashboardMode == .monitor
        let hideDMG = theme.hideReadOnlyDiskImages
        let needTemp = dashboardOpen || theme.menuBarItems.contains(where: { $0.kind == .temperature && $0.isEnabled })
        let needGPU = monitorOpen || theme.menuBarItems.contains(where: { $0.kind == .gpu && $0.isEnabled })
        let needNet = monitorOpen || theme.menuBarItems.contains(where: { $0.kind == .network && $0.isEnabled })
        let needDiskIO = monitorOpen || theme.menuBarItems.contains(where: { $0.kind == .diskIO && $0.isEnabled })
        let needVolumes = dashboardOpen || theme.menuBarItems.contains(where: { $0.kind == .diskSpace && $0.isEnabled })

        queue.async { [weak self] in
            guard let self else { return }
            let result = self.collector.collect(
                dashboardOpen: monitorOpen,
                hideReadOnlyDiskImages: hideDMG,
                includeThermal: needTemp,
                includeGPU: needGPU,
                includeNetwork: needNet,
                includeDiskIO: needDiskIO,
                includeVolumes: needVolumes
            )
            Task { @MainActor [weak self] in
                self?.apply(result)
            }
        }
    }

    func sendSignal(_ signal: Int32, to pid: pid_t) -> Result<Void, ProcessSignalError> {
        if kill(pid, signal) == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                self?.triggerImmediateSample()
            }
            return .success(())
        }
        switch errno {
        case EPERM:
            return .failure(.permissionDenied(pid: pid))
        case ESRCH:
            return .failure(.processNotFound(pid: pid))
        default:
            return .failure(.failed(code: errno))
        }
    }

    private func startTimer() {
        timer?.cancel()
        let newTimer = DispatchSource.makeTimerSource(queue: queue)
        let intervalNs = UInt64(currentInterval * 1_000_000_000)
        newTimer.schedule(deadline: .now() + currentInterval, repeating: .nanoseconds(Int(intervalNs)), leeway: .milliseconds(50))
        newTimer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isPaused else { return }
                self.triggerImmediateSample()
            }
        }
        newTimer.resume()
        timer = newTimer
    }

    private func apply(_ result: TelemetrySnapshot) {
        snapshot = result

        let sample = TelemetrySample(
            timestamp: result.timestamp,
            cpuTotal: result.cpu.totalUsage,
            cpuUser: result.cpu.userUsage,
            cpuSystem: result.cpu.systemUsage,
            gpuTotal: result.gpu.deviceUtilization,
            memoryPercent: result.memory.usedPercentage,
            diskReadMBs: result.diskIO.readBytesPerSec / (1024.0 * 1024.0),
            diskWriteMBs: result.diskIO.writeBytesPerSec / (1024.0 * 1024.0),
            netDownKBps: result.network.downloadBytesPerSec / 1024.0,
            netUpKBps: result.network.uploadBytesPerSec / 1024.0
        )

        history.append(sample)
        if history.count > maxHistoryCount {
            history.removeFirst(history.count - maxHistoryCount)
        }

        cpuSparkline.append(result.cpu.totalUsage)
        if cpuSparkline.count > maxSparklineCount {
            cpuSparkline.removeFirst(cpuSparkline.count - maxSparklineCount)
        }
    }
}

// MARK: - Background Native Telemetry Collector

private final class TelemetryCollector: @unchecked Sendable {
    private struct RawCPUTicks {
        let user: UInt64
        let system: UInt64
        let idle: UInt64
        let nice: UInt64
    }

    private struct RawNetSample {
        let rxBytes: UInt64
        let txBytes: UInt64
    }

    // Cached static hardware metadata
    private let chipName: String
    private let clusterMap: [Int: CoreClusterType]
    private let pCoreCount: Int
    private let eCoreCount: Int
    private let gpuModelName: String
    private let gpuCoreCount: Int
    private let totalRAM: UInt64
    private let pageSize: UInt64
    private let bootTime: TimeInterval
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64
    private let currentUID: uid_t = getuid()

    // Previous tick state for delta calculations
    private var prevCPUTicks: [RawCPUTicks] = []
    private var prevDiskReadBytes: UInt64?
    private var prevDiskWriteBytes: UInt64?
    private var prevNetSamples: [String: RawNetSample] = [:]
    private var sessionNetBaseline: [String: RawNetSample] = [:]
    private var peakNetDown: Double = 0
    private var peakNetUp: Double = 0
    private var prevSampleTime: CFAbsoluteTime?
    private var prevProcCPUNs: [pid_t: UInt64] = [:]
    private var prevProcSampleTime: CFAbsoluteTime?
    private var uidUserCache: [uid_t: String] = [:]
    private var cachedVolumes: [DiskVolumeInfo] = []
    private var lastVolumeRefresh: CFAbsoluteTime = 0
    private var cachedHIDSensors: [(service: AnyObject, lowerName: String)] = []
    private var cachedPSMetrics: [pid_t: (cpu: Double, rssBytes: UInt64, name: String, comm: String)] = [:]
    private var lastPSRefresh: CFAbsoluteTime = 0

    // IOHID temperature client via dynamic lookup
    private let hidClient: AnyObject?
    private let hidCopyServices: (@convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?)?
    private let hidCopyProperty: (@convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<AnyObject>?)?
    private let hidCopyEvent: (@convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> Unmanaged<AnyObject>?)?
    private let hidGetFloatValue: (@convention(c) (UnsafeMutableRawPointer, UInt32) -> Double)?

    init() {
        self.chipName = Self.readSysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        self.totalRAM = ProcessInfo.processInfo.physicalMemory

        var ps: vm_size_t = 0
        host_page_size(mach_host_self(), &ps)
        self.pageSize = UInt64(ps > 0 ? ps : 16384)

        var boottime = timeval()
        var btSize = MemoryLayout<timeval>.stride
        if sysctlbyname("kern.boottime", &boottime, &btSize, nil, 0) == 0 {
            self.bootTime = Double(boottime.tv_sec) + Double(boottime.tv_usec) / 1_000_000.0
        } else {
            self.bootTime = Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        }

        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        self.timebaseNumer = UInt64(tb.numer > 0 ? tb.numer : 1)
        self.timebaseDenom = UInt64(tb.denom > 0 ? tb.denom : 1)

        let topology = Self.discoverCoreTopology()
        self.clusterMap = topology.map
        self.pCoreCount = topology.pCount
        self.eCoreCount = topology.eCount

        let gpuMeta = Self.discoverGPUMetadata()
        self.gpuModelName = gpuMeta.model ?? self.chipName
        self.gpuCoreCount = gpuMeta.cores

        // Setup IOHID temperature sensors (works without root on Apple Silicon)
        if let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) {
            typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
            typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Void
            typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?
            typealias CopyPropertyFn = @convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<AnyObject>?
            typealias CopyEventFn = @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
            typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double

            if let createSym = dlsym(handle, "IOHIDEventSystemClientCreate"),
               let matchSym = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
               let servicesSym = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
               let propSym = dlsym(handle, "IOHIDServiceClientCopyProperty"),
               let eventSym = dlsym(handle, "IOHIDServiceClientCopyEvent"),
               let floatSym = dlsym(handle, "IOHIDEventGetFloatValue") {
                let createFn = unsafeBitCast(createSym, to: CreateFn.self)
                let matchFn = unsafeBitCast(matchSym, to: SetMatchingFn.self)
                if let client = createFn(kCFAllocatorDefault)?.takeRetainedValue() {
                    let clientPtr = Unmanaged.passUnretained(client).toOpaque()
                    matchFn(clientPtr, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary)
                    self.hidClient = client
                    self.hidCopyServices = unsafeBitCast(servicesSym, to: CopyServicesFn.self)
                    self.hidCopyProperty = unsafeBitCast(propSym, to: CopyPropertyFn.self)
                    self.hidCopyEvent = unsafeBitCast(eventSym, to: CopyEventFn.self)
                    self.hidGetFloatValue = unsafeBitCast(floatSym, to: GetFloatFn.self)
                    return
                }
            }
        }
        self.hidClient = nil
        self.hidCopyServices = nil
        self.hidCopyProperty = nil
        self.hidCopyEvent = nil
        self.hidGetFloatValue = nil
    }

    func invalidateVolumeCache() {
        lastVolumeRefresh = 0
    }

    func collect(
        dashboardOpen: Bool,
        hideReadOnlyDiskImages: Bool,
        includeThermal: Bool,
        includeGPU: Bool,
        includeNetwork: Bool,
        includeDiskIO: Bool,
        includeVolumes: Bool
    ) -> TelemetrySnapshot {
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = max(0.05, prevSampleTime.map { now - $0 } ?? 1.0)
        prevSampleTime = now

        var snap = TelemetrySnapshot()
        snap.timestamp = Date()
        snap.cpu = collectCPU()
        if includeGPU {
            snap.gpu = collectGPU()
        } else {
            snap.gpu = GPUTelemetry(modelName: gpuModelName, coreCount: gpuCoreCount)
        }
        snap.thermal = includeThermal ? collectThermal() : ThermalTelemetry(thermalState: ProcessInfo.processInfo.thermalState)
        snap.memory = collectMemory()

        if includeVolumes {
            if now - lastVolumeRefresh >= 5.0 || cachedVolumes.isEmpty {
                cachedVolumes = collectVolumes(hideReadOnlyDiskImages: hideReadOnlyDiskImages)
                lastVolumeRefresh = now
            }
            snap.volumes = cachedVolumes
        } else {
            snap.volumes = cachedVolumes
        }

        if includeDiskIO {
            snap.diskIO = collectDiskIO(elapsed: elapsed)
        }

        if includeNetwork {
            snap.network = collectNetwork(elapsed: elapsed)
        }

        if dashboardOpen {
            let procResult = collectProcesses(now: now)
            snap.processes = procResult.processes
            snap.totalProcessCount = procResult.totalCount
        }

        return snap
    }

    // MARK: - CPU

    private func collectCPU() -> CPUTelemetry {
        var telemetry = CPUTelemetry()
        telemetry.chipName = chipName
        telemetry.uptimeSeconds = max(0, Date().timeIntervalSince1970 - bootTime)

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            telemetry.loadAverage = (loads[0], loads[1], loads[2])
        }

        var numCPUs: natural_t = 0
        var cpuInfoPtr: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfoPtr,
            &numCPUInfo
        )

        guard kr == KERN_SUCCESS, let cpuInfo = cpuInfoPtr else {
            return telemetry
        }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(bitPattern: cpuInfo),
                vm_size_t(Int(numCPUInfo) * MemoryLayout<integer_t>.stride)
            )
        }

        let coreCount = Int(numCPUs)
        var currentTicks: [RawCPUTicks] = []
        currentTicks.reserveCapacity(coreCount)

        for i in 0..<coreCount {
            let base = i * Int(CPU_STATE_MAX)
            let user = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_USER)]))
            let system = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(bitPattern: Int64(cpuInfo[base + Int(CPU_STATE_NICE)]))
            currentTicks.append(RawCPUTicks(user: user, system: system, idle: idle, nice: nice))
        }

        var cores: [CPUCoreUsage] = []
        cores.reserveCapacity(coreCount)

        var pIndex = 0
        var eIndex = 0
        var sumTotal = 0.0
        var sumUser = 0.0
        var sumSystem = 0.0
        var sumIdle = 0.0
        var pSum = 0.0
        var pTotal = 0
        var eSum = 0.0
        var eTotal = 0

        for i in 0..<coreCount {
            let cluster = clusterMap[i] ?? .unknown
            let label: String
            switch cluster {
            case .performance:
                label = "P\(pIndex)"
                pIndex += 1
            case .efficiency:
                label = "E\(eIndex)"
                eIndex += 1
            case .unknown:
                label = "C\(i)"
            }

            var userPct = 0.0
            var sysPct = 0.0
            var idlePct = 100.0
            var totalPct = 0.0

            if prevCPUTicks.count == coreCount {
                let prev = prevCPUTicks[i]
                let cur = currentTicks[i]
                let dUser = cur.user >= prev.user ? cur.user - prev.user : 0
                let dSys = cur.system >= prev.system ? cur.system - prev.system : 0
                let dNice = cur.nice >= prev.nice ? cur.nice - prev.nice : 0
                let dIdle = cur.idle >= prev.idle ? cur.idle - prev.idle : 0
                let total = dUser + dSys + dNice + dIdle
                if total > 0 {
                    userPct = Double(dUser + dNice) / Double(total) * 100.0
                    sysPct = Double(dSys) / Double(total) * 100.0
                    idlePct = Double(dIdle) / Double(total) * 100.0
                    totalPct = min(100.0, max(0.0, userPct + sysPct))
                }
            }

            cores.append(CPUCoreUsage(
                id: i,
                label: label,
                cluster: cluster,
                usage: totalPct,
                user: userPct,
                system: sysPct
            ))

            sumTotal += totalPct
            sumUser += userPct
            sumSystem += sysPct
            sumIdle += idlePct

            if cluster == .performance {
                pSum += totalPct
                pTotal += 1
            } else if cluster == .efficiency {
                eSum += totalPct
                eTotal += 1
            }
        }

        prevCPUTicks = currentTicks

        // Sort cores so P-cores appear first or in crisp order, keeping E/P grouped nicely
        let sortedCores = cores.sorted { lhs, rhs in
            if lhs.cluster != rhs.cluster {
                return lhs.cluster == .performance || (lhs.cluster == .efficiency && rhs.cluster == .unknown)
            }
            return lhs.id < rhs.id
        }

        telemetry.cores = sortedCores
        telemetry.totalCoreCount = coreCount
        telemetry.pCoreCount = pTotal > 0 ? pTotal : pCoreCount
        telemetry.eCoreCount = eTotal > 0 ? eTotal : eCoreCount
        if coreCount > 0 {
            telemetry.totalUsage = sumTotal / Double(coreCount)
            telemetry.userUsage = sumUser / Double(coreCount)
            telemetry.systemUsage = sumSystem / Double(coreCount)
            telemetry.idleUsage = sumIdle / Double(coreCount)
        }
        if pTotal > 0 {
            telemetry.pCoreAverage = pSum / Double(pTotal)
        }
        if eTotal > 0 {
            telemetry.eCoreAverage = eSum / Double(eTotal)
        }
        return telemetry
    }

    // MARK: - GPU

    private func collectGPU() -> GPUTelemetry {
        var gpu = GPUTelemetry()
        gpu.modelName = gpuModelName
        gpu.coreCount = gpuCoreCount

        guard let matching = IOServiceMatching("AGXAccelerator") else { return gpu }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return gpu
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            if let propRef = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0) {
                let stats = propRef.takeRetainedValue() as? [String: Any]
                if let stats {
                    if let dev = stats["Device Utilization %"] as? NSNumber {
                        gpu.deviceUtilization = min(100, max(0, dev.doubleValue))
                    }
                    if let ren = stats["Renderer Utilization %"] as? NSNumber {
                        gpu.rendererUtilization = min(100, max(0, ren.doubleValue))
                    }
                    if let til = stats["Tiler Utilization %"] as? NSNumber {
                        gpu.tilerUtilization = min(100, max(0, til.doubleValue))
                    }
                    if let inUse = stats["In use system memory"] as? NSNumber {
                        gpu.inUseMemoryBytes = inUse.uint64Value
                    }
                    if let alloc = stats["Alloc system memory"] as? NSNumber {
                        gpu.allocatedMemoryBytes = alloc.uint64Value
                    }
                    break
                }
            }
        }
        return gpu
    }

    // MARK: - Thermal / Temperature

    private func collectThermal() -> ThermalTelemetry {
        var thermal = ThermalTelemetry()
        thermal.thermalState = ProcessInfo.processInfo.thermalState

        guard let hidClient,
              let copyServices = hidCopyServices,
              let copyProperty = hidCopyProperty,
              let copyEvent = hidCopyEvent,
              let getFloat = hidGetFloatValue else {
            return thermal
        }

        if cachedHIDSensors.isEmpty {
            let clientPtr = Unmanaged.passUnretained(hidClient).toOpaque()
            guard let services = copyServices(clientPtr)?.takeRetainedValue() as? [AnyObject] else {
                return thermal
            }
            cachedHIDSensors = services.compactMap { service in
                let sPtr = Unmanaged.passUnretained(service).toOpaque()
                guard let prodName = copyProperty(sPtr, "Product" as CFString)?.takeRetainedValue() as? String else {
                    return nil
                }
                let lower = prodName.lowercased()
                if lower.contains("tcal") { return nil }
                return (service, lower)
            }
        }

        var cpuTemps: [Double] = []
        var gpuTemps: [Double] = []
        var ssdTemps: [Double] = []
        var allTemps: [Double] = []

        for entry in cachedHIDSensors {
            let sPtr = Unmanaged.passUnretained(entry.service).toOpaque()
            let lower = entry.lowerName

            guard let event = copyEvent(sPtr, 15, 0, 0)?.takeRetainedValue() else {
                continue
            }
            let ePtr = Unmanaged.passUnretained(event).toOpaque()
            let celsius = getFloat(ePtr, 15 << 16)
            guard celsius > 5.0 && celsius < 125.0 else { continue }

            allTemps.append(celsius)

            if lower.contains("nand") {
                ssdTemps.append(celsius)
            } else if lower.contains("gpu") || lower.contains("pmu2 tdie") {
                gpuTemps.append(celsius)
            } else if lower.contains("tdie") || lower.contains("acc") || lower.contains("soc") {
                cpuTemps.append(celsius)
            }
        }

        if !cpuTemps.isEmpty {
            thermal.socTempCelsius = cpuTemps.reduce(0, +) / Double(cpuTemps.count)
        } else if !allTemps.isEmpty {
            thermal.socTempCelsius = allTemps.reduce(0, +) / Double(allTemps.count)
        }
        if !gpuTemps.isEmpty {
            thermal.gpuTempCelsius = gpuTemps.reduce(0, +) / Double(gpuTemps.count)
        }
        if !ssdTemps.isEmpty {
            thermal.ssdTempCelsius = ssdTemps.reduce(0, +) / Double(ssdTemps.count)
        }
        thermal.peakTempCelsius = allTemps.max()

        return thermal
    }

    // MARK: - Memory & Swap

    private func collectMemory() -> MemoryTelemetry {
        var mem = MemoryTelemetry()
        mem.totalBytes = totalRAM

        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var vmStat = vm_statistics64_data_t()

        let kr = withUnsafeMutablePointer(to: &vmStat) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        if kr == KERN_SUCCESS {
            let internalPages = UInt64(vmStat.internal_page_count) * pageSize
            let purgeable = UInt64(vmStat.purgeable_count) * pageSize
            let external = UInt64(vmStat.external_page_count) * pageSize
            let wired = UInt64(vmStat.wire_count) * pageSize
            let compressed = UInt64(vmStat.compressor_page_count) * pageSize

            let appMemory = internalPages > purgeable ? internalPages - purgeable : 0
            let used = min(totalRAM, appMemory + wired + compressed)
            let cached = external + purgeable

            mem.appBytes = appMemory
            mem.wiredBytes = wired
            mem.compressedBytes = compressed
            mem.usedBytes = used
            mem.cachedBytes = cached
            mem.availableBytes = totalRAM > used ? totalRAM - used : 0
        }

        var xsw = xsw_usage()
        var xswSize = MemoryLayout<xsw_usage>.stride
        if sysctlbyname("vm.swapusage", &xsw, &xswSize, nil, 0) == 0 {
            mem.swapTotalBytes = xsw.xsu_total
            mem.swapUsedBytes = xsw.xsu_used
        }

        var pressureLevel: Int32 = 1
        var pSize = MemoryLayout<Int32>.stride
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureLevel, &pSize, nil, 0) == 0 {
            mem.pressureLevel = MemoryPressureLevel(rawValue: Int(pressureLevel)) ?? .normal
        }

        return mem
    }

    // MARK: - Storage & Disk I/O

    private func collectVolumes(hideReadOnlyDiskImages: Bool) -> [DiskVolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsRemovableKey,
            .volumeIsReadOnlyKey,
            .volumeLocalizedFormatDescriptionKey
        ]

        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        var volumes: [DiskVolumeInfo] = []
        for url in urls {
            guard let rv = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            guard let total = rv.volumeTotalCapacity, total > 0 else { continue }
            let isInternal = rv.volumeIsInternal ?? false
            let isReadOnly = rv.volumeIsReadOnly ?? false
            let isRemovable = rv.volumeIsRemovable ?? false

            if hideReadOnlyDiskImages && isReadOnly && !isInternal {
                continue
            }

            let availImportant = rv.volumeAvailableCapacityForImportantUsage ?? 0
            let availRaw = Int64(rv.volumeAvailableCapacity ?? 0)
            let free = UInt64(max(0, availImportant > 0 ? availImportant : availRaw))

            volumes.append(DiskVolumeInfo(
                name: rv.volumeName ?? url.lastPathComponent,
                mountPath: url.path,
                fileSystem: rv.volumeLocalizedFormatDescription ?? "APFS",
                totalBytes: UInt64(total),
                freeBytes: free,
                isInternal: isInternal,
                isRemovable: isRemovable,
                isReadOnly: isReadOnly
            ))
        }

        return volumes.sorted { lhs, rhs in
            if lhs.isInternal != rhs.isInternal { return lhs.isInternal }
            return lhs.totalBytes > rhs.totalBytes
        }
    }

    private func collectDiskIO(elapsed: Double) -> DiskIOTelemetry {
        var io = DiskIOTelemetry()
        guard let matching = IOServiceMatching("IOBlockStorageDriver") else { return io }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return io
        }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            if let propRef = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0),
               let stats = propRef.takeRetainedValue() as? [String: Any] {
                if let r = stats["Bytes (Read)"] as? NSNumber {
                    totalRead &+= r.uint64Value
                }
                if let w = stats["Bytes (Write)"] as? NSNumber {
                    totalWrite &+= w.uint64Value
                }
            }
        }

        if let prevR = prevDiskReadBytes, totalRead >= prevR {
            io.readBytesPerSec = Double(totalRead - prevR) / elapsed
        }
        if let prevW = prevDiskWriteBytes, totalWrite >= prevW {
            io.writeBytesPerSec = Double(totalWrite - prevW) / elapsed
        }

        prevDiskReadBytes = totalRead
        prevDiskWriteBytes = totalWrite
        io.totalReadBytes = totalRead
        io.totalWriteBytes = totalWrite
        return io
    }

    // MARK: - Network (64-bit NET_RT_IFLIST2 + getifaddrs IPv4)

    private func collectNetwork(elapsed: Double) -> NetworkTelemetry {
        var net = NetworkTelemetry()

        // 1. Collect IPv4 addresses by interface via getifaddrs
        var ipMap: [String: String] = [:]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifap) == 0 {
            var ptr = ifap
            while let current = ptr {
                let flags = Int32(current.pointee.ifa_flags)
                let isUp = (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0
                if isUp,
                   let addr = current.pointee.ifa_addr,
                   addr.pointee.sa_family == UInt8(AF_INET) {
                    let name = String(cString: current.pointee.ifa_name)
                    var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuffer)
                        if !ip.hasPrefix("169.254.") {
                            ipMap[name] = ip
                        }
                    }
                }
                ptr = current.pointee.ifa_next
            }
            freeifaddrs(ifap)
        }

        // 2. Collect 64-bit traffic counters via sysctl NET_RT_IFLIST2
        var counters: [String: RawNetSample] = [:]
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        if sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 {
            var buf = [UInt8](repeating: 0, count: len)
            if sysctl(&mib, UInt32(mib.count), &buf, &len, nil, 0) == 0 {
                buf.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    var offset = 0
                    while offset + MemoryLayout<if_msghdr>.stride <= len {
                        let hdr = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr.self).pointee
                        let msgLen = Int(hdr.ifm_msglen)
                        guard msgLen > 0, offset + msgLen <= len else { break }

                        if hdr.ifm_type == UInt8(RTM_IFINFO2),
                           offset + MemoryLayout<if_msghdr2>.stride <= len {
                            let hdr2 = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr2.self).pointee
                            var nameBuf = [CChar](repeating: 0, count: Int(IFNAMSIZ) + 1)
                            if if_indextoname(UInt32(hdr2.ifm_index), &nameBuf) != nil {
                                let name = String(cString: nameBuf)
                                if name.hasPrefix("en") {
                                    counters[name] = RawNetSample(
                                        rxBytes: hdr2.ifm_data.ifi_ibytes,
                                        txBytes: hdr2.ifm_data.ifi_obytes
                                    )
                                }
                            }
                        }
                        offset += msgLen
                    }
                }
            }
        }

        // Choose best active primary interface: en* with IPv4 and highest total bytes
        let candidateNames = Set(counters.keys).union(ipMap.keys).filter { $0.hasPrefix("en") }
        let sortedCandidates = candidateNames.sorted { lhs, rhs in
            let lHasIP = ipMap[lhs] != nil
            let rHasIP = ipMap[rhs] != nil
            if lHasIP != rHasIP { return lHasIP }
            let lBytes = (counters[lhs]?.rxBytes ?? 0) + (counters[lhs]?.txBytes ?? 0)
            let rBytes = (counters[rhs]?.rxBytes ?? 0) + (counters[rhs]?.txBytes ?? 0)
            return lBytes > rBytes
        }

        let primary = sortedCandidates.first ?? "en0"
        net.activeInterface = primary
        net.localIP = ipMap[primary] ?? "Offline"
        net.activeInterfacesCount = ipMap.count
        net.interfaceDisplayName = Self.interfaceTypeName(for: primary)

        var totalDownSpeed = 0.0
        var totalUpSpeed = 0.0
        var sessionRx: UInt64 = 0
        var sessionTx: UInt64 = 0

        for (iface, sample) in counters {
            if sessionNetBaseline[iface] == nil {
                sessionNetBaseline[iface] = sample
            }
            if let prev = prevNetSamples[iface] {
                let dRx = sample.rxBytes >= prev.rxBytes ? sample.rxBytes - prev.rxBytes : 0
                let dTx = sample.txBytes >= prev.txBytes ? sample.txBytes - prev.txBytes : 0
                if iface == primary || ipMap[iface] != nil {
                    totalDownSpeed += Double(dRx) / elapsed
                    totalUpSpeed += Double(dTx) / elapsed
                }
            }
            if let base = sessionNetBaseline[iface], ipMap[iface] != nil || iface == primary {
                sessionRx &+= sample.rxBytes >= base.rxBytes ? sample.rxBytes - base.rxBytes : 0
                sessionTx &+= sample.txBytes >= base.txBytes ? sample.txBytes - base.txBytes : 0
            }
        }

        prevNetSamples = counters
        peakNetDown = max(peakNetDown, totalDownSpeed)
        peakNetUp = max(peakNetUp, totalUpSpeed)

        net.downloadBytesPerSec = totalDownSpeed
        net.uploadBytesPerSec = totalUpSpeed
        net.peakDownloadBytesPerSec = peakNetDown
        net.peakUploadBytesPerSec = peakNetUp
        net.sessionDownloadBytes = sessionRx
        net.sessionUploadBytes = sessionTx

        return net
    }

    // MARK: - Process Manager (libproc + sysctl KERN_PROC_ALL + ps supplement for root daemons)

    private func collectProcesses(now: CFAbsoluteTime) -> (processes: [ProcessMetric], totalCount: Int) {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else {
            return ([], 0)
        }

        let capacity = size / MemoryLayout<kinfo_proc>.stride + 32
        var kprocs = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = kprocs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &kprocs, &size, nil, 0) == 0 else {
            return ([], 0)
        }

        let count = size / MemoryLayout<kinfo_proc>.stride
        let elapsedNs = prevProcSampleTime.map { max(50_000_000.0, (now - $0) * 1_000_000_000.0) }
        var newProcCPUNs: [pid_t: UInt64] = [:]
        newProcCPUNs.reserveCapacity(count)

        var unreadablePids: Set<pid_t> = []
        var items: [ProcessMetric] = []
        items.reserveCapacity(count)

        var pendingRootInfo: [(pid: pid_t, name: String, user: String, uid: uid_t)] = []

        for i in 0..<count {
            let kp = kprocs[i]
            let pid = kp.kp_proc.p_pid
            if pid <= 0 { continue }

            let uid = kp.kp_eproc.e_ucred.cr_uid
            let userName = username(for: uid)
            let isOwn = (uid == currentUID)

            var taskInfo = proc_taskallinfo()
            let taskBytes = proc_pidinfo(
                pid,
                PROC_PIDTASKALLINFO,
                0,
                &taskInfo,
                Int32(MemoryLayout<proc_taskallinfo>.stride)
            )

            if taskBytes == Int32(MemoryLayout<proc_taskallinfo>.stride) {
                let rawName = withUnsafePointer(to: taskInfo.pbsd.pbi_name) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) { String(cString: $0) }
                }
                let commName = withUnsafePointer(to: taskInfo.pbsd.pbi_comm) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) { String(cString: $0) }
                }
                let procName = !rawName.isEmpty ? rawName : commName

                var pathBuf = [CChar](repeating: 0, count: 1024)
                let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
                let fullPath = pathLen > 0 ? String(cString: pathBuf) : procName

                let totalTicks = taskInfo.ptinfo.pti_total_user &+ taskInfo.ptinfo.pti_total_system
                let cpuNs = (totalTicks / timebaseDenom) * timebaseNumer
                newProcCPUNs[pid] = cpuNs

                var cpuPct = 0.0
                if let prevNs = prevProcCPUNs[pid], let elapsedNs, cpuNs >= prevNs {
                    cpuPct = Double(cpuNs - prevNs) / elapsedNs * 100.0
                }

                var ru = rusage_info_v4()
                let ruRes = withUnsafeMutablePointer(to: &ru) { ptr in
                    ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
                        proc_pid_rusage(pid, RUSAGE_INFO_V4, rptr)
                    }
                }
                let memBytes = (ruRes == 0 && ru.ri_phys_footprint > 0)
                    ? ru.ri_phys_footprint
                    : taskInfo.ptinfo.pti_resident_size

                let displayName = Self.cleanAppName(rawName: procName, fullPath: fullPath)
                items.append(ProcessMetric(
                    id: pid,
                    name: displayName,
                    commandPath: fullPath,
                    user: userName,
                    threads: Int(taskInfo.ptinfo.pti_threadnum),
                    cpuPercent: cpuPct,
                    memoryBytes: memBytes,
                    isOwnedByCurrentUser: isOwn
                ))
            } else {
                let comm = withUnsafePointer(to: kp.kp_proc.p_comm) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) { String(cString: $0) }
                }
                unreadablePids.insert(pid)
                pendingRootInfo.append((pid: pid, name: comm, user: userName, uid: uid))
            }
        }

        // Fast ps supplement ONLY for root/other-user PIDs blocked by EPERM (throttled to every 3s)
        if !unreadablePids.isEmpty {
            if now - lastPSRefresh >= 3.0 || cachedPSMetrics.isEmpty {
                cachedPSMetrics = Self.fetchPSMetrics(for: unreadablePids)
                lastPSRefresh = now
            }
            for rootProc in pendingRootInfo {
                let stat = cachedPSMetrics[rootProc.pid]
                items.append(ProcessMetric(
                    id: rootProc.pid,
                    name: stat?.name ?? rootProc.name,
                    commandPath: stat?.comm ?? rootProc.name,
                    user: rootProc.user,
                    threads: 1,
                    cpuPercent: stat?.cpu ?? 0.0,
                    memoryBytes: stat?.rssBytes ?? 0,
                    isOwnedByCurrentUser: false
                ))
            }
        }

        prevProcCPUNs = newProcCPUNs
        prevProcSampleTime = now
        return (items, count)
    }

    private func username(for uid: uid_t) -> String {
        if let cached = uidUserCache[uid] { return cached }
        let name: String
        if let pw = getpwuid(uid) {
            name = String(cString: pw.pointee.pw_name)
        } else {
            name = "\(uid)"
        }
        uidUserCache[uid] = name
        return name
    }

    private static func fetchPSMetrics(for targetPids: Set<pid_t>) -> [pid_t: (cpu: Double, rssBytes: UInt64, name: String, comm: String)] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axo", "pid=,%cpu=,rss=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
        } catch {
            return [:]
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        guard let text = String(data: data, encoding: .utf8) else { return [:] }
        var map: [pid_t: (Double, UInt64, String, String)] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 4,
                  let pid = pid_t(parts[0]),
                  targetPids.contains(pid),
                  let cpu = Double(parts[1]),
                  let rssKB = UInt64(parts[2]) else {
                continue
            }
            let comm = String(parts[3])
            let short = URL(fileURLWithPath: comm).lastPathComponent
            map[pid] = (cpu, rssKB * 1024, short.isEmpty ? comm : short, comm)
        }
        return map
    }

    // MARK: - Static Hardware Discovery Helpers

    private static func readSysctlString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readSysctlInt(_ key: String) -> Int? {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.stride
        guard sysctlbyname(key, &val, &size, nil, 0) == 0 else { return nil }
        return Int(val)
    }

    private static func discoverCoreTopology() -> (map: [Int: CoreClusterType], pCount: Int, eCount: Int) {
        var map: [Int: CoreClusterType] = [:]
        var pCount = 0
        var eCount = 0

        let cpusEntry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        if cpusEntry != 0 {
            defer { IOObjectRelease(cpusEntry) }
            var iter: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(cpusEntry, "IODeviceTree", &iter) == KERN_SUCCESS {
                defer { IOObjectRelease(iter) }
                var child = IOIteratorNext(iter)
                while child != 0 {
                    defer {
                        IOObjectRelease(child)
                        child = IOIteratorNext(iter)
                    }
                    let nameData = IORegistryEntryCreateCFProperty(child, "name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
                    let clusterData = IORegistryEntryCreateCFProperty(child, "cluster-type" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data

                    if let nameData,
                       let name = String(data: nameData, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0")),
                       name.hasPrefix("cpu"),
                       let idx = Int(name.dropFirst(3)) {
                        let clusterStr = clusterData.flatMap {
                            String(data: $0, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
                        }
                        if clusterStr == "P" {
                            map[idx] = .performance
                            pCount += 1
                        } else if clusterStr == "E" {
                            map[idx] = .efficiency
                            eCount += 1
                        } else {
                            map[idx] = .unknown
                        }
                    }
                }
            }
        }

        if map.isEmpty {
            let p = readSysctlInt("hw.perflevel0.physicalcpu") ?? 0
            let e = readSysctlInt("hw.perflevel1.physicalcpu") ?? 0
            for i in 0..<e { map[i] = .efficiency }
            for i in e..<(e + p) { map[i] = .performance }
            pCount = p
            eCount = e
        }

        return (map, pCount, eCount)
    }

    private static func discoverGPUMetadata() -> (model: String?, cores: Int) {
        guard let matching = IOServiceMatching("AGXAccelerator") else { return (nil, 0) }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
            return (nil, 0)
        }
        defer { IOObjectRelease(iter) }

        var model: String?
        var cores = 0
        let service = IOIteratorNext(iter)
        if service != 0 {
            defer { IOObjectRelease(service) }
            if let m = IORegistryEntryCreateCFProperty(service, "model" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String {
                model = m
            }
            if let c = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                cores = c.intValue
            }
        }
        return (model, cores)
    }

    private static func interfaceTypeName(for bsdName: String) -> String {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        for iface in interfaces {
            if let name = SCNetworkInterfaceGetBSDName(iface) as String?, name == bsdName {
                if let localized = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String? {
                    return localized
                }
                if let type = SCNetworkInterfaceGetInterfaceType(iface) as String? {
                    if type == kSCNetworkInterfaceTypeIEEE80211 as String { return "Wi-Fi" }
                    if type == kSCNetworkInterfaceTypeEthernet as String { return "Ethernet" }
                }
            }
        }
        return bsdName == "en1" ? "Wi-Fi" : "Ethernet"
    }

    private static func cleanAppName(rawName: String, fullPath: String) -> String {
        if !rawName.isEmpty && rawName != "launchd" {
            if fullPath.contains(".app/Contents/") {
                let parts = fullPath.components(separatedBy: ".app/")
                if let appName = parts.first?.components(separatedBy: "/").last, !appName.isEmpty {
                    let leaf = URL(fileURLWithPath: fullPath).lastPathComponent
                    if leaf == appName {
                        return appName
                    }
                    return rawName.count >= leaf.count ? rawName : leaf
                }
            }
            return rawName
        }
        let leaf = URL(fileURLWithPath: fullPath).lastPathComponent
        return leaf.isEmpty ? "process" : leaf
    }
}
