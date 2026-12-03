import Foundation
import SwiftUI

// MARK: - Telemetry Models

enum CoreClusterType: String, Codable, Sendable {
    case performance = "P"
    case efficiency = "E"
    case unknown = "C"

    var displayName: String {
        switch self {
        case .performance: return "Performance"
        case .efficiency: return "Efficiency"
        case .unknown: return "Core"
        }
    }
}

struct CPUCoreUsage: Identifiable, Sendable {
    let id: Int
    let label: String
    let cluster: CoreClusterType
    let usage: Double
    let user: Double
    let system: Double
}

struct CPUTelemetry: Sendable {
    var totalUsage: Double = 0
    var userUsage: Double = 0
    var systemUsage: Double = 0
    var idleUsage: Double = 100
    var pCoreAverage: Double = 0
    var eCoreAverage: Double = 0
    var cores: [CPUCoreUsage] = []
    var loadAverage: (Double, Double, Double) = (0, 0, 0)
    var uptimeSeconds: TimeInterval = 0
    var chipName: String = "Apple Silicon"
    var totalCoreCount: Int = 0
    var pCoreCount: Int = 0
    var eCoreCount: Int = 0
}

struct GPUTelemetry: Sendable {
    var modelName: String = "Apple GPU"
    var coreCount: Int = 0
    var deviceUtilization: Double = 0
    var rendererUtilization: Double = 0
    var tilerUtilization: Double = 0
    var inUseMemoryBytes: UInt64 = 0
    var allocatedMemoryBytes: UInt64 = 0
}

struct ThermalTelemetry: Sendable {
    var socTempCelsius: Double? = nil
    var gpuTempCelsius: Double? = nil
    var ssdTempCelsius: Double? = nil
    var peakTempCelsius: Double? = nil
    var thermalState: ProcessInfo.ThermalState = .nominal

    var thermalStateLabel: String {
        switch thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        @unknown default: return "Nominal"
        }
    }
}

enum MemoryPressureLevel: Int, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}

struct MemoryTelemetry: Sendable {
    var totalBytes: UInt64 = 0
    var usedBytes: UInt64 = 0
    var appBytes: UInt64 = 0
    var wiredBytes: UInt64 = 0
    var compressedBytes: UInt64 = 0
    var cachedBytes: UInt64 = 0
    var availableBytes: UInt64 = 0
    var swapUsedBytes: UInt64 = 0
    var swapTotalBytes: UInt64 = 0
    var pressureLevel: MemoryPressureLevel = .normal

    var usedPercentage: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100, max(0, Double(usedBytes) / Double(totalBytes) * 100.0))
    }

    var swapPercentage: Double {
        guard swapTotalBytes > 0 else { return 0 }
        return min(100, max(0, Double(swapUsedBytes) / Double(swapTotalBytes) * 100.0))
    }
}

struct DiskVolumeInfo: Identifiable, Sendable {
    var id: String { mountPath }
    let name: String
    let mountPath: String
    let fileSystem: String
    let totalBytes: UInt64
    let freeBytes: UInt64
    let isInternal: Bool
    let isRemovable: Bool
    let isReadOnly: Bool

    var usedBytes: UInt64 {
        totalBytes > freeBytes ? totalBytes - freeBytes : 0
    }

    var usedPercentage: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100, max(0, Double(usedBytes) / Double(totalBytes) * 100.0))
    }
}

struct DiskIOTelemetry: Sendable {
    var readBytesPerSec: Double = 0
    var writeBytesPerSec: Double = 0
    var totalReadBytes: UInt64 = 0
    var totalWriteBytes: UInt64 = 0
}

struct NetworkTelemetry: Sendable {
    var activeInterface: String = "en0"
    var interfaceDisplayName: String = "Network"
    var localIP: String = "—"
    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var peakDownloadBytesPerSec: Double = 0
    var peakUploadBytesPerSec: Double = 0
    var sessionDownloadBytes: UInt64 = 0
    var sessionUploadBytes: UInt64 = 0
    var activeInterfacesCount: Int = 0
}

struct ProcessMetric: Identifiable, Sendable {
    let id: pid_t
    let name: String
    let commandPath: String
    let user: String
    let threads: Int
    let cpuPercent: Double
    let memoryBytes: UInt64
    let isOwnedByCurrentUser: Bool
}

struct TelemetrySample: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let cpuTotal: Double
    let cpuUser: Double
    let cpuSystem: Double
    let gpuTotal: Double
    let memoryPercent: Double
    let diskReadMBs: Double
    let diskWriteMBs: Double
    let netDownKBps: Double
    let netUpKBps: Double

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        cpuTotal: Double,
        cpuUser: Double,
        cpuSystem: Double,
        gpuTotal: Double,
        memoryPercent: Double,
        diskReadMBs: Double,
        diskWriteMBs: Double,
        netDownKBps: Double,
        netUpKBps: Double
    ) {
        self.id = id
        self.timestamp = timestamp
        self.cpuTotal = cpuTotal
        self.cpuUser = cpuUser
        self.cpuSystem = cpuSystem
        self.gpuTotal = gpuTotal
        self.memoryPercent = memoryPercent
        self.diskReadMBs = diskReadMBs
        self.diskWriteMBs = diskWriteMBs
        self.netDownKBps = netDownKBps
        self.netUpKBps = netUpKBps
    }
}

struct TelemetrySnapshot: Sendable {
    var timestamp: Date = Date()
    var cpu = CPUTelemetry()
    var gpu = GPUTelemetry()
    var thermal = ThermalTelemetry()
    var memory = MemoryTelemetry()
    var volumes: [DiskVolumeInfo] = []
    var diskIO = DiskIOTelemetry()
    var network = NetworkTelemetry()
    var processes: [ProcessMetric] = []
    var totalProcessCount: Int = 0
}

// MARK: - Settings & Configuration Models

enum MenuBarMetricKind: String, Codable, CaseIterable, Identifiable {
    case cpu
    case gpu
    case memory
    case network
    case temperature
    case diskIO
    case diskSpace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU Usage"
        case .gpu: return "GPU Usage"
        case .memory: return "Memory"
        case .network: return "Network Speed"
        case .temperature: return "SoC Temperature"
        case .diskIO: return "Disk I/O Speed"
        case .diskSpace: return "Internal SSD Space"
        }
    }

    var shortLabel: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "MEM"
        case .network: return "NET"
        case .temperature: return "TEMP"
        case .diskIO: return "DISK"
        case .diskSpace: return "SSD"
        }
    }

    var sfSymbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "sparkles.rectangle.stack"
        case .memory: return "memorychip"
        case .network: return "arrow.up.arrow.down"
        case .temperature: return "thermometer.medium"
        case .diskIO: return "internaldrive"
        case .diskSpace: return "externaldrive.badge.checkmark"
        }
    }
}

enum MenuBarDisplayStyle: String, Codable, CaseIterable, Identifiable {
    case stackedLabel = "Stacked Label"
    case stackedGraph = "Stacked + Bars"
    case compactText = "Compact Text"
    case iconAndText = "Icon + Text"
    case miniGraph = "Mini Line Graph"
    case barGauge = "Equalizer Bars"
    case ringGauge = "Circular Ring"
    case pillBadge = "Pill Badge"

    var id: String { rawValue }
}

enum MenuBarColorMode: String, Codable, CaseIterable, Identifiable {
    case themeAccents = "Theme Accents"
    case monochrome = "Pure Monochrome"
    case trafficLight = "Load Traffic Colors"

    var id: String { rawValue }
}

enum MenuBarSpacing: String, Codable, CaseIterable, Identifiable {
    case tight = "Compact"
    case normal = "Standard"
    case relaxed = "Spacious"

    var id: String { rawValue }

    var gapPoints: CGFloat {
        switch self {
        case .tight: return 6.0
        case .normal: return 10.0
        case .relaxed: return 14.0
        }
    }
}

enum MenuBarNetworkFormat: String, Codable, CaseIterable, Identifiable {
    case fullUnit = "0 KB/s"
    case compact = "0K"
    case arrowsFull = "↓ 0 KB/s"
    case arrowsCompact = "↓0K"

    var id: String { rawValue }

    var showArrows: Bool {
        self == .arrowsFull || self == .arrowsCompact
    }

    var isCompact: Bool {
        self == .compact || self == .arrowsCompact
    }
}

enum MenuBarLayoutPreset: String, CaseIterable, Identifiable {
    case statsStacked = "Stats Stacked"
    case btopTelemetry = "btop Telemetry"
    case minimalRings = "Minimal Rings"
    case equalizerPro = "Equalizer Pro"
    case pillDeck = "Pill Deck"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .statsStacked: return "Clean two-row CPU, MEM, and network readout"
        case .btopTelemetry: return "Sparklines, equalizer bars, rings & stacked net"
        case .minimalRings: return "Apple Watch style progress rings + compact net"
        case .equalizerPro: return "Live per-core CPU bars + stacked disk & net"
        case .pillDeck: return "Rounded tinted capsules with theme accents"
        }
    }
}

struct MenuBarItemConfig: Codable, Identifiable, Equatable {
    var kind: MenuBarMetricKind
    var isEnabled: Bool
    var style: MenuBarDisplayStyle

    var id: MenuBarMetricKind { kind }

    static let defaults: [MenuBarItemConfig] = [
        MenuBarItemConfig(kind: .cpu, isEnabled: true, style: .miniGraph),
        MenuBarItemConfig(kind: .gpu, isEnabled: true, style: .iconAndText),
        MenuBarItemConfig(kind: .memory, isEnabled: true, style: .stackedLabel),
        MenuBarItemConfig(kind: .network, isEnabled: true, style: .stackedLabel),
        MenuBarItemConfig(kind: .temperature, isEnabled: false, style: .pillBadge),
        MenuBarItemConfig(kind: .diskIO, isEnabled: false, style: .stackedLabel),
        MenuBarItemConfig(kind: .diskSpace, isEnabled: false, style: .ringGauge)
    ]
}

enum DashboardCardKind: String, Codable, CaseIterable, Identifiable {
    case cpuGpu
    case memory
    case disks
    case network
    case processes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpuGpu: return "CPU & GPU Telemetry"
        case .memory: return "Memory & Swap"
        case .disks: return "Storage & Disk I/O"
        case .network: return "Network Traffic"
        case .processes: return "Process Manager"
        }
    }

    var subtitle: String {
        switch self {
        case .cpuGpu: return "Total load, P/E core split, GPU utilization, and live charts"
        case .memory: return "Segmented RAM pressure, cached memory, and swap usage"
        case .disks: return "Internal SSD, external drives, and real-time read/write throughput"
        case .network: return "Active interface, IP address, live download/upload graph, and totals"
        case .processes: return "Searchable process list with Terminate and Force Kill actions"
        }
    }

    var sfSymbol: String {
        switch self {
        case .cpuGpu: return "cpu.fill"
        case .memory: return "memorychip.fill"
        case .disks: return "internaldrive.fill"
        case .network: return "network"
        case .processes: return "list.bullet.rectangle.portrait.fill"
        }
    }
}

enum TemperatureUnit: String, Codable, CaseIterable, Identifiable {
    case celsius = "°C"
    case fahrenheit = "°F"

    var id: String { rawValue }

    func format(_ celsius: Double) -> String {
        switch self {
        case .celsius:
            return String(format: "%.0f°C", celsius)
        case .fahrenheit:
            let f = celsius * 9.0 / 5.0 + 32.0
            return String(format: "%.0f°F", f)
        }
    }
}

enum MemoryMenuFormat: String, Codable, CaseIterable, Identifiable {
    case percentage = "Percentage"
    case usedGB = "Used GB"
    case usedTotal = "Used / Total"
    case both = "GB & %"

    var id: String { rawValue }
}

enum ProcessSortKey: String, Codable, CaseIterable, Identifiable {
    case cpu = "CPU %"
    case memory = "Memory"
    case name = "Name"
    case pid = "PID"

    var id: String { rawValue }
}

enum AppThemeID: String, Codable, CaseIterable, Identifiable {
    case obsidianDark = "Obsidian Dark"
    case crimsonPulse = "Crimson Pulse"
    case cyberNeon = "Cyber Neon"
    case macOSNative = "macOS Native"

    var id: String { rawValue }
}

// MARK: - Workspace Mode & Maintenance Models

enum DashboardWorkspaceMode: String, CaseIterable, Identifiable {
    case monitor = "Monitor"
    case maintenance = "Clean & Optimize"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .monitor: return "waveform.path.ecg"
        case .maintenance: return "sparkles"
        }
    }
}

enum MaintenanceToolTab: String, CaseIterable, Identifiable {
    case deepClean = "Deep Clean"
    case uninstaller = "Uninstaller"
    case optimize = "Optimize"
    case diskAnalyzer = "Disk Usage"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .deepClean: return "trash.slash"
        case .uninstaller: return "square.stack.3d.up.slash"
        case .optimize: return "bolt.shield"
        case .diskAnalyzer: return "chart.bar.xaxis"
        }
    }
}

enum CleanCategoryKind: String, CaseIterable, Identifiable, Sendable {
    case userCaches = "User & App Caches"
    case systemLogs = "System & App Logs"
    case trash = "Trash"
    case oldDownloads = "Downloads (> 30 Days)"
    case mediaCaches = "Media & Render Caches"
    case devCaches = "Developer & Package Caches"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .userCaches: return "~/Library/Caches (safely excludes system-protected items)"
        case .systemLogs: return "~/Library/Logs & diagnostic crash logs"
        case .trash: return "~/.Trash contents"
        case .oldDownloads: return "~/Downloads items unmodified for 30+ days"
        case .mediaCaches: return "Adobe Premiere/AE Media & Peak Caches, DaVinci CacheClip, Xcode DerivedData"
        case .devCaches: return "Homebrew, npm, pip, Yarn, pnpm & SwiftPM download caches"
        }
    }

    var symbol: String {
        switch self {
        case .userCaches: return "archivebox"
        case .systemLogs: return "doc.text.magnifyingglass"
        case .trash: return "trash"
        case .oldDownloads: return "arrow.down.doc"
        case .mediaCaches: return "film.stack"
        case .devCaches: return "hammer"
        }
    }

    var defaultSelected: Bool {
        switch self {
        case .userCaches, .systemLogs, .trash, .mediaCaches:
            return true
        case .oldDownloads, .devCaches:
            return false
        }
    }
}

struct CleanItem: Identifiable, Sendable {
    let id: String
    let name: String
    let url: URL
    let sizeBytes: UInt64
    let modifiedDate: Date?
    var isSelected: Bool
}

struct CleanCategory: Identifiable, Sendable {
    let kind: CleanCategoryKind
    var isSelected: Bool
    var items: [CleanItem]

    var id: CleanCategoryKind { kind }

    var totalBytes: UInt64 {
        items.reduce(0) { $0 &+ $1.sizeBytes }
    }

    var selectedBytes: UInt64 {
        items.filter(\.isSelected).reduce(0) { $0 &+ $1.sizeBytes }
    }
}

enum OptimizeTaskKind: String, CaseIterable, Identifiable, Sendable {
    case flushDNS = "Flush DNS Cache"
    case refreshQuickLook = "Refresh QuickLook & Fonts"
    case rebuildLaunchServices = "Rebuild LaunchServices"
    case refreshDock = "Refresh Dock & Finder"
    case purgeRAM = "Free Inactive RAM"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .flushDNS: return "Clears user DNS resolver cache instantly (no password)"
        case .refreshQuickLook: return "Resets QuickLook thumbnails, preview & user font caches"
        case .rebuildLaunchServices: return "Repairs Open With menus & checks broken login agents"
        case .refreshDock: return "Refreshes macOS Dock & menu bar UI responsiveness"
        case .purgeRAM: return "Reclaims inactive disk caches + resets system mDNSResponder"
        }
    }

    var symbol: String {
        switch self {
        case .flushDNS: return "network.badge.shield.half.filled"
        case .refreshQuickLook: return "eye.trianglebadge.exclamationmark"
        case .rebuildLaunchServices: return "arrow.triangle.2.circlepath"
        case .refreshDock: return "dock.rectangle"
        case .purgeRAM: return "memorychip"
        }
    }

    var requiresAdmin: Bool {
        switch self {
        case .purgeRAM:
            return true
        case .flushDNS, .refreshQuickLook, .rebuildLaunchServices, .refreshDock:
            return false
        }
    }
}

enum OptimizeTaskStatus: Equatable, Sendable {
    case idle
    case running
    case succeeded(String)
    case failed(String)
}

struct BrokenLoginItem: Identifiable, Sendable {
    let id: String
    let label: String
    let plistURL: URL
    let missingExecutable: String
    var isSelected: Bool
}

struct InstalledAppItem: Identifiable, Sendable {
    let id: String
    let name: String
    let bundleID: String?
    let version: String
    let url: URL
    let sizeBytes: UInt64
    let isInUserApplications: Bool
}

struct AppLeftoverItem: Identifiable, Sendable {
    let id: String
    let category: String
    let name: String
    let url: URL
    let sizeBytes: UInt64
    var isSelected: Bool
}

struct DiskNode: Identifiable, Sendable {
    let id: String
    let name: String
    let url: URL
    let sizeBytes: UInt64
    let isDirectory: Bool
    let childCount: Int
    let children: [DiskNode]
}

// MARK: - Formatting Helpers

enum PulseFormat {
    static func bytes(_ value: UInt64, decimals: Int = 1) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(value)
        var idx = 0
        while v >= 1024.0 && idx < units.count - 1 {
            v /= 1024.0
            idx += 1
        }
        if idx <= 1 {
            return String(format: "%.0f %@", v, units[idx])
        }
        return String(format: "%.\(decimals)f %@", v, units[idx])
    }

    static func decimalBytes(_ value: UInt64, decimals: Int = 1) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(value)
        var idx = 0
        while v >= 1000.0 && idx < units.count - 1 {
            v /= 1000.0
            idx += 1
        }
        if idx <= 1 {
            return String(format: "%.0f %@", v, units[idx])
        }
        return String(format: "%.\(decimals)f %@", v, units[idx])
    }

    static func speed(_ bytesPerSec: Double, compact: Bool = false) -> String {
        let kb = bytesPerSec / 1024.0
        if kb < 1.0 {
            return compact ? "0K" : "0 KB/s"
        } else if kb < 1000.0 {
            return compact ? String(format: "%.0fK", kb) : String(format: "%.0f KB/s", kb)
        } else {
            let mb = kb / 1024.0
            if mb < 10.0 {
                return compact ? String(format: "%.1fM", mb) : String(format: "%.1f MB/s", mb)
            }
            return compact ? String(format: "%.0fM", mb) : String(format: "%.0f MB/s", mb)
        }
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 {
            return String(format: "%dd %02dh %02dm", days, hours, mins)
        }
        return String(format: "%02dh %02dm", hours, mins)
    }
}

struct CrispPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.78 : 1.0)
    }
}

enum CreatorInfo {
    static let handle = "@rabbyedits.ai"
    static let instagramURL = URL(string: "https://www.instagram.com/rabbyedits.ai/")!
    static let githubURL = URL(string: "https://github.com/rabbyedits-ai")!
    static let versionLabel = "SYSPULSE v1.0 · Apple Silicon"
}
