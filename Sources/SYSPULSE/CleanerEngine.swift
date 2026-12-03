import AppKit
import Foundation
import LocalAuthentication

// MARK: - Shared Storage & Admin Privilege Helpers

enum MaintenanceError: LocalizedError {
    case cancelled
    case authFailed(String)
    case commandFailed(String)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Action cancelled."
        case .authFailed(let msg):
            return msg
        case .commandFailed(let msg):
            return msg
        case .unsafePath(let path):
            return "Blocked unsafe path: \(path)"
        }
    }
}

enum AdminPrivilegeManager {
    /// Verifies user identity via Touch ID (or macOS password fallback when Touch ID hardware is absent).
    static func authenticate(reason: String, enabled: Bool) async -> Result<Void, MaintenanceError> {
        guard enabled else { return .success(()) }

        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return .failure(.authFailed(authError?.localizedDescription ?? "Authentication unavailable."))
        }

        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return ok ? .success(()) : .failure(.cancelled)
        } catch let laErr as LAError {
            if laErr.code == .userCancel || laErr.code == .appCancel || laErr.code == .systemCancel {
                return .failure(.cancelled)
            }
            return .failure(.authFailed(laErr.localizedDescription))
        } catch {
            return .failure(.authFailed(error.localizedDescription))
        }
    }

    /// Runs a shell command with a single native macOS administrator privilege prompt (SecurityAgent handles Touch ID/password).
    static func runPrivilegedShell(
        _ command: String,
        reason: String,
        requireTouchID: Bool
    ) async -> Result<String, MaintenanceError> {
        _ = reason
        _ = requireTouchID
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let escaped = command
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                let source = "do shell script \"\(escaped)\" with administrator privileges"

                var errorDict: NSDictionary?
                let script = NSAppleScript(source: source)
                let output = script?.executeAndReturnError(&errorDict)

                if let errorDict {
                    let code = (errorDict[NSAppleScript.errorNumber] as? Int) ?? -1
                    if code == -128 {
                        continuation.resume(returning: .failure(.cancelled))
                    } else {
                        let msg = (errorDict[NSAppleScript.errorMessage] as? String) ?? "Administrator command failed."
                        continuation.resume(returning: .failure(.commandFailed(msg)))
                    }
                    return
                }
                continuation.resume(returning: .success(output?.stringValue ?? ""))
            }
        }
    }

    static func runStandardProcess(_ executable: String, arguments: [String]) async -> Result<String, MaintenanceError> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: executable)
                task.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                task.standardOutput = outPipe
                task.standardError = errPipe

                do {
                    try task.run()
                    task.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    if task.terminationStatus == 0 {
                        continuation.resume(returning: .success(outStr))
                    } else {
                        let msg = errStr.trimmingCharacters(in: .whitespacesAndNewlines)
                        continuation.resume(returning: .failure(.commandFailed(msg.isEmpty ? "Exit code \(task.terminationStatus)" : msg)))
                    }
                } catch {
                    continuation.resume(returning: .failure(.commandFailed(error.localizedDescription)))
                }
            }
        }
    }
}

enum StorageHelper {
    private static let sizeKeys: Set<URLResourceKey> = [
        .isRegularFileKey,
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileSizeKey
    ]

    static func itemSize(at url: URL) -> UInt64 {
        let fm = FileManager.default
        guard let rv = try? url.resourceValues(forKeys: sizeKeys) else { return 0 }
        if rv.isSymbolicLink == true {
            return UInt64(max(0, rv.fileSize ?? 0))
        }
        if rv.isDirectory != true {
            let bytes = rv.totalFileAllocatedSize ?? rv.fileSize ?? 0
            return UInt64(max(0, bytes))
        }

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(sizeKeys),
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var total: UInt64 = 0
        for case let childURL as URL in enumerator {
            guard let childRV = try? childURL.resourceValues(forKeys: sizeKeys) else { continue }
            if childRV.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if childRV.isDirectory != true {
                let b = childRV.totalFileAllocatedSize ?? childRV.fileSize ?? 0
                total &+= UInt64(max(0, b))
            }
        }
        return total
    }

    static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    static func removePermanently(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}

// MARK: - Cleaner & System Optimize Engine

@MainActor
final class CleanerEngine: ObservableObject {
    static let shared = CleanerEngine()

    @Published var categories: [CleanCategory] = []
    @Published var isScanning: Bool = false
    @Published var isCleaning: Bool = false
    @Published var scanSummary: String = "Run Smart Scan to discover safely reclaimable caches, logs, and render files."
    @Published var lastActionBanner: String? = nil
    @Published var lastActionIsError: Bool = false

    @Published var optimizeStates: [OptimizeTaskKind: OptimizeTaskStatus] = {
        var map: [OptimizeTaskKind: OptimizeTaskStatus] = [:]
        for kind in OptimizeTaskKind.allCases {
            map[kind] = .idle
        }
        return map
    }()

    @Published var brokenLoginItems: [BrokenLoginItem] = []

    private var scanTask: Task<Void, Never>?

    private init() {}

    var totalReclaimableBytes: UInt64 {
        categories.reduce(0) { $0 &+ $1.totalBytes }
    }

    var selectedReclaimableBytes: UInt64 {
        categories.reduce(0) { total, cat in
            if !cat.isSelected { return total }
            return total &+ cat.selectedBytes
        }
    }

    var selectedItemCount: Int {
        categories.reduce(0) { count, cat in
            guard cat.isSelected else { return count }
            return count + cat.items.filter(\.isSelected).count
        }
    }

    func toggleCategory(_ kind: CleanCategoryKind) {
        guard let idx = categories.firstIndex(where: { $0.kind == kind }) else { return }
        let newState = !categories[idx].isSelected
        categories[idx].isSelected = newState
        for i in categories[idx].items.indices {
            categories[idx].items[i].isSelected = newState
        }
    }

    func toggleItem(category kind: CleanCategoryKind, itemID: String) {
        guard let cIdx = categories.firstIndex(where: { $0.kind == kind }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        categories[cIdx].items[iIdx].isSelected.toggle()
        categories[cIdx].isSelected = categories[cIdx].items.contains(where: \.isSelected)
    }

    // MARK: - Smart Scan

    func runSmartScan() {
        scanTask?.cancel()
        isScanning = true
        lastActionBanner = nil
        scanSummary = "Scanning caches, logs, downloads, and media render files…"

        scanTask = Task {
            let scanned = await Task.detached(priority: .userInitiated) {
                Self.performSafeScan()
            }.value

            guard !Task.isCancelled else { return }
            categories = scanned
            isScanning = false
            let total = totalReclaimableBytes
            let itemCount = scanned.reduce(0) { $0 + $1.items.count }
            scanSummary = itemCount == 0
                ? "Your Mac looks spotless — no safe junk found."
                : "Found \(PulseFormat.bytes(total)) across \(itemCount) items."
        }
    }

    // MARK: - Clean Selected

    func cleanSelected(permanent: Bool) {
        guard !isCleaning else { return }
        let targets: [(category: CleanCategoryKind, item: CleanItem)] = categories.flatMap { cat in
            guard cat.isSelected else { return [(CleanCategoryKind, CleanItem)]() }
            return cat.items.filter(\.isSelected).map { (cat.kind, $0) }
        }
        guard !targets.isEmpty else { return }

        isCleaning = true
        lastActionBanner = nil
        let requireTouchID = ThemeManager.shared.requireTouchIDForAdmin

        Task {
            if permanent {
                let auth = await AdminPrivilegeManager.authenticate(
                    reason: "Authenticate to permanently delete \(targets.count) selected items.",
                    enabled: requireTouchID
                )
                if case .failure(let err) = auth {
                    isCleaning = false
                    lastActionIsError = true
                    lastActionBanner = err.localizedDescription
                    return
                }
            }

            let result = await Task.detached(priority: .userInitiated) {
                var removedIDs = Set<String>()
                var freedBytes: UInt64 = 0
                var failedCount = 0

                for (category, item) in targets {
                    guard Self.isSafeCleanupTarget(item.url) else {
                        failedCount += 1
                        continue
                    }
                    do {
                        if permanent || category == .trash {
                            try StorageHelper.removePermanently(item.url)
                        } else {
                            try StorageHelper.moveToTrash(item.url)
                        }
                        removedIDs.insert(item.id)
                        freedBytes &+= item.sizeBytes
                    } catch {
                        failedCount += 1
                    }
                }
                return (removedIDs, freedBytes, failedCount)
            }.value

            // Remove cleaned items from categories
            for i in categories.indices {
                categories[i].items.removeAll { result.0.contains($0.id) }
                if categories[i].items.isEmpty {
                    categories[i].isSelected = false
                }
            }

            isCleaning = false
            let verb = permanent ? "Permanently freed" : "Cleaned"
            if result.2 > 0 {
                lastActionIsError = false
                lastActionBanner = "\(verb) \(PulseFormat.bytes(result.1)) (\(result.0.count) items). \(result.2) in-use or protected items were skipped."
            } else {
                lastActionIsError = false
                lastActionBanner = "\(verb) \(PulseFormat.bytes(result.1)) across \(result.0.count) items."
            }
        }
    }

    // MARK: - System Optimize

    func runAllSafeOptimizations() {
        Task {
            for kind in [OptimizeTaskKind.flushDNS, .refreshQuickLook, .rebuildLaunchServices] {
                await executeOptimizeTask(kind)
            }
        }
    }

    func runOptimizeTask(_ kind: OptimizeTaskKind) {
        if case .running = optimizeStates[kind] { return }
        Task {
            await executeOptimizeTask(kind)
        }
    }

    private func executeOptimizeTask(_ kind: OptimizeTaskKind) async {
        if case .running = optimizeStates[kind] { return }
        optimizeStates[kind] = .running
        let requireTouchID = ThemeManager.shared.requireTouchIDForAdmin

        switch kind {
        case .flushDNS:
            let res = await AdminPrivilegeManager.runStandardProcess(
                "/usr/bin/dscacheutil",
                arguments: ["-flushcache"]
            )
            switch res {
            case .success:
                optimizeStates[kind] = .succeeded("User DNS cache flushed")
            case .failure(let err):
                optimizeStates[kind] = .failed(err.localizedDescription)
            }

        case .refreshQuickLook:
            let res = await AdminPrivilegeManager.runStandardProcess(
                "/bin/sh",
                arguments: ["-c", "/usr/bin/qlmanage -r >/dev/null 2>&1 && /usr/bin/qlmanage -r cache >/dev/null 2>&1 && /usr/bin/atsutil databases -removeUser >/dev/null 2>&1"]
            )
            switch res {
            case .success:
                optimizeStates[kind] = .succeeded("QuickLook & font caches refreshed")
            case .failure(let err):
                optimizeStates[kind] = .failed(err.localizedDescription)
            }

        case .rebuildLaunchServices:
            let lsPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            let res = await AdminPrivilegeManager.runStandardProcess(
                lsPath,
                arguments: ["-kill", "-r", "-domain", "user"]
            )
            let broken = await Task.detached(priority: .utility) {
                Self.scanBrokenLaunchAgents()
            }.value
            brokenLoginItems = broken

            switch res {
            case .success:
                let suffix = broken.isEmpty ? "0 broken agents" : "\(broken.count) broken agent(s)"
                optimizeStates[kind] = .succeeded("LaunchServices rebuilt · \(suffix)")
            case .failure(let err):
                optimizeStates[kind] = .failed(err.localizedDescription)
            }

        case .refreshDock:
            let res = await AdminPrivilegeManager.runStandardProcess(
                "/usr/bin/killall",
                arguments: ["Dock"]
            )
            switch res {
            case .success:
                optimizeStates[kind] = .succeeded("Dock & UI refreshed")
            case .failure(let err):
                optimizeStates[kind] = .failed(err.localizedDescription)
            }

        case .purgeRAM:
            let beforeUsed = SystemMonitor.shared.snapshot.memory.usedBytes
            let res = await AdminPrivilegeManager.runPrivilegedShell(
                "/usr/sbin/purge && /usr/bin/killall -HUP mDNSResponder",
                reason: "Purge inactive memory caches and reset system DNS",
                requireTouchID: requireTouchID
            )
            switch res {
            case .success:
                SystemMonitor.shared.triggerImmediateSample()
                try? await Task.sleep(nanoseconds: 600_000_000)
                let afterUsed = SystemMonitor.shared.snapshot.memory.usedBytes
                if beforeUsed > afterUsed {
                    optimizeStates[kind] = .succeeded("Purged \(PulseFormat.bytes(beforeUsed - afterUsed)) RAM + DNS reset")
                } else {
                    optimizeStates[kind] = .succeeded("Inactive RAM purged + DNS reset")
                }
            case .failure(let err):
                optimizeStates[kind] = .failed(err.localizedDescription)
            }
        }
    }

    func scanBrokenAgentsOnly() {
        Task {
            let broken = await Task.detached(priority: .utility) {
                Self.scanBrokenLaunchAgents()
            }.value
            brokenLoginItems = broken
        }
    }

    func toggleBrokenLoginItem(_ id: String) {
        guard let idx = brokenLoginItems.firstIndex(where: { $0.id == id }) else { return }
        brokenLoginItems[idx].isSelected.toggle()
    }

    func removeSelectedBrokenLoginItems() {
        let targets = brokenLoginItems.filter(\.isSelected)
        guard !targets.isEmpty else { return }

        Task {
            let removed = await Task.detached(priority: .userInitiated) {
                var removedIDs = Set<String>()
                for item in targets {
                    if Self.isSafeCleanupTarget(item.plistURL) {
                        if (try? StorageHelper.moveToTrash(item.plistURL)) != nil {
                            removedIDs.insert(item.id)
                        }
                    }
                }
                return removedIDs
            }.value

            brokenLoginItems.removeAll { removed.contains($0.id) }
            lastActionIsError = false
            lastActionBanner = "Moved \(removed.count) broken LaunchAgent plist(s) to Trash."
        }
    }

    // MARK: - Private Scanning Logic (Background Thread)

    nonisolated private static func performSafeScan() -> [CleanCategory] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        var results: [CleanCategory] = []

        // 1. User & App Caches
        let cachesDir = home.appendingPathComponent("Library/Caches")
        let protectedCaches: Set<String> = [
            "com.apple.Safari",
            "com.apple.bird",
            "com.apple.CloudKit",
            "com.apple.HomeKit",
            "com.apple.parsecd",
            "com.apple.nsurlsessiond",
            "com.apple.apfsd",
            "CloudKit"
        ]
        let devManagedCaches: Set<String> = [
            "Homebrew", "pip", "Yarn", "pnpm", "org.swift.swiftpm", "go-build", "com.apple.dt.Xcode"
        ]
        let cacheItems = scanTopLevelChildren(
            in: cachesDir,
            excludingNames: protectedCaches.union(devManagedCaches),
            minBytes: 100_000,
            defaultSelected: CleanCategoryKind.userCaches.defaultSelected
        )
        results.append(CleanCategory(
            kind: .userCaches,
            isSelected: CleanCategoryKind.userCaches.defaultSelected && !cacheItems.isEmpty,
            items: cacheItems
        ))

        // 2. System & App Logs
        let logDirs = [
            home.appendingPathComponent("Library/Logs"),
            home.appendingPathComponent("Library/Logs/DiagnosticReports")
        ]
        var logItems: [CleanItem] = []
        for dir in logDirs {
            logItems.append(contentsOf: scanTopLevelChildren(
                in: dir,
                excludingNames: ["DiagnosticReports"],
                minBytes: 1_024,
                defaultSelected: CleanCategoryKind.systemLogs.defaultSelected
            ))
        }
        logItems.sort { $0.sizeBytes > $1.sizeBytes }
        results.append(CleanCategory(
            kind: .systemLogs,
            isSelected: CleanCategoryKind.systemLogs.defaultSelected && !logItems.isEmpty,
            items: logItems
        ))

        // 3. Trash
        let trashDir = home.appendingPathComponent(".Trash")
        let trashItems = scanTopLevelChildren(
            in: trashDir,
            excludingNames: [],
            minBytes: 1,
            defaultSelected: CleanCategoryKind.trash.defaultSelected
        )
        results.append(CleanCategory(
            kind: .trash,
            isSelected: CleanCategoryKind.trash.defaultSelected && !trashItems.isEmpty,
            items: trashItems
        ))

        // 4. Downloads > 30 days
        let downloadsDir = home.appendingPathComponent("Downloads")
        let cutoffDate = Date().addingTimeInterval(-30 * 86400)
        let oldDownloadItems = scanTopLevelChildren(
            in: downloadsDir,
            excludingNames: [],
            minBytes: 1,
            olderThan: cutoffDate,
            defaultSelected: CleanCategoryKind.oldDownloads.defaultSelected
        )
        results.append(CleanCategory(
            kind: .oldDownloads,
            isSelected: CleanCategoryKind.oldDownloads.defaultSelected && !oldDownloadItems.isEmpty,
            items: oldDownloadItems
        ))

        // 5. Media & Render Caches (Adobe Premiere/AE, DaVinci, Final Cut, Xcode DerivedData)
        let mediaTargets: [(label: String, url: URL)] = [
            ("Adobe Media Cache", home.appendingPathComponent("Library/Application Support/Adobe/Common/Media Cache")),
            ("Adobe Media Cache Files", home.appendingPathComponent("Library/Application Support/Adobe/Common/Media Cache Files")),
            ("Adobe Peak Files", home.appendingPathComponent("Library/Application Support/Adobe/Common/Peak Files")),
            ("Adobe Analyzer Cache", home.appendingPathComponent("Library/Application Support/Adobe/Common/Analyzer Cache Files")),
            ("Adobe Metadata Cache", home.appendingPathComponent("Library/Application Support/Adobe/Common/Metadata Cache")),
            ("DaVinci Resolve CacheClip", home.appendingPathComponent("Movies/CacheClip")),
            ("DaVinci Support CacheClip", home.appendingPathComponent("Library/Application Support/Blackmagic Design/DaVinci Resolve/CacheClip")),
            ("Xcode DerivedData", home.appendingPathComponent("Library/Developer/Xcode/DerivedData")),
            ("Xcode Cache", home.appendingPathComponent("Library/Caches/com.apple.dt.Xcode"))
        ]
        var mediaItems: [CleanItem] = []
        for target in mediaTargets {
            guard fm.fileExists(atPath: target.url.path) else { continue }
            let children = scanTopLevelChildren(
                in: target.url,
                excludingNames: [],
                minBytes: 10_240,
                prefixLabel: target.label,
                defaultSelected: CleanCategoryKind.mediaCaches.defaultSelected
            )
            mediaItems.append(contentsOf: children)
        }
        mediaItems.sort { $0.sizeBytes > $1.sizeBytes }
        results.append(CleanCategory(
            kind: .mediaCaches,
            isSelected: CleanCategoryKind.mediaCaches.defaultSelected && !mediaItems.isEmpty,
            items: mediaItems
        ))

        // 6. Developer & Package Caches
        let devTargets: [(label: String, url: URL)] = [
            ("Homebrew Cache", home.appendingPathComponent("Library/Caches/Homebrew")),
            ("pip Cache", home.appendingPathComponent("Library/Caches/pip")),
            ("npm Cache", home.appendingPathComponent(".npm/_cacache")),
            ("Yarn Cache", home.appendingPathComponent("Library/Caches/Yarn")),
            ("pnpm Store Cache", home.appendingPathComponent("Library/Caches/pnpm")),
            ("SwiftPM Cache", home.appendingPathComponent("Library/Caches/org.swift.swiftpm")),
            ("Go Build Cache", home.appendingPathComponent("Library/Caches/go-build"))
        ]
        var devItems: [CleanItem] = []
        for target in devTargets where fm.fileExists(atPath: target.url.path) {
            let sz = StorageHelper.itemSize(at: target.url)
            if sz >= 100_000 {
                devItems.append(CleanItem(
                    id: target.url.path,
                    name: target.label,
                    url: target.url,
                    sizeBytes: sz,
                    modifiedDate: nil,
                    isSelected: CleanCategoryKind.devCaches.defaultSelected
                ))
            }
        }
        devItems.sort { $0.sizeBytes > $1.sizeBytes }
        results.append(CleanCategory(
            kind: .devCaches,
            isSelected: CleanCategoryKind.devCaches.defaultSelected && !devItems.isEmpty,
            items: devItems
        ))

        return results
    }

    nonisolated private static func scanTopLevelChildren(
        in directory: URL,
        excludingNames: Set<String>,
        minBytes: UInt64,
        olderThan cutoff: Date? = nil,
        prefixLabel: String? = nil,
        defaultSelected: Bool
    ) -> [CleanItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.nameKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }

        var items: [CleanItem] = []
        for url in urls {
            let name = url.lastPathComponent
            if name == ".DS_Store" || name == ".localized" { continue }
            if excludingNames.contains(name) { continue }

            let rv = try? url.resourceValues(forKeys: Set(keys))
            let modDate = rv?.contentModificationDate ?? rv?.addedToDirectoryDate
            if let cutoff {
                guard let modDate, modDate < cutoff else { continue }
            }

            let size = StorageHelper.itemSize(at: url)
            guard size >= minBytes else { continue }

            let displayName = prefixLabel.map { "\($0): \(name)" } ?? name
            items.append(CleanItem(
                id: url.path,
                name: displayName,
                url: url,
                sizeBytes: size,
                modifiedDate: modDate,
                isSelected: defaultSelected
            ))
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    nonisolated private static func scanBrokenLaunchAgents() -> [BrokenLoginItem] {
        let fm = FileManager.default
        let agentsDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        guard let urls = try? fm.contentsOfDirectory(at: agentsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }

        var broken: [BrokenLoginItem] = []
        for url in urls where url.pathExtension == "plist" {
            guard let dict = NSDictionary(contentsOf: url) as? [String: Any] else { continue }
            let label = (dict["Label"] as? String) ?? url.deletingPathExtension().lastPathComponent
            var execPath: String?
            if let prog = dict["Program"] as? String {
                execPath = prog
            } else if let args = dict["ProgramArguments"] as? [String], let first = args.first {
                execPath = first
            }
            guard let execPath, execPath.hasPrefix("/") else { continue }
            if !fm.fileExists(atPath: execPath) {
                broken.append(BrokenLoginItem(
                    id: url.path,
                    label: label,
                    plistURL: url,
                    missingExecutable: execPath,
                    isSelected: true
                ))
            }
        }
        return broken
    }

    nonisolated static func isSafeCleanupTarget(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

        // Never delete root/home/system roots or critical folders
        let forbiddenPrefixes = [
            "/System", "/usr", "/bin", "/sbin", "/private/var/db",
            "\(home)/Library/Keychains",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages",
            "\(home)/Documents",
            "\(home)/Desktop",
            "\(home)/Pictures",
            "\(home)/Music"
        ]
        for bad in forbiddenPrefixes {
            if path == bad || path.hasPrefix(bad + "/") {
                return false
            }
        }

        let allowedRoots = [
            "\(home)/Library/Caches/",
            "\(home)/Library/Logs/",
            "\(home)/.Trash/",
            "\(home)/Downloads/",
            "\(home)/Library/Application Support/Adobe/Common/Media Cache/",
            "\(home)/Library/Application Support/Adobe/Common/Media Cache Files/",
            "\(home)/Library/Application Support/Adobe/Common/Peak Files/",
            "\(home)/Library/Application Support/Adobe/Common/Analyzer Cache Files/",
            "\(home)/Library/Application Support/Adobe/Common/Metadata Cache/",
            "\(home)/Movies/CacheClip/",
            "\(home)/Library/Application Support/Blackmagic Design/DaVinci Resolve/CacheClip/",
            "\(home)/Library/Developer/Xcode/DerivedData/",
            "\(home)/Library/LaunchAgents/",
            "\(home)/.npm/_cacache"
        ]
        return allowedRoots.contains { path.hasPrefix($0) || path == $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    }
}
