import AppKit
import Foundation

@MainActor
final class AppUninstaller: ObservableObject {
    static let shared = AppUninstaller()

    @Published var apps: [InstalledAppItem] = []
    @Published var selectedApp: InstalledAppItem? = nil
    @Published var leftovers: [AppLeftoverItem] = []
    @Published var isLoadingApps: Bool = false
    @Published var isScanningLeftovers: Bool = false
    @Published var isUninstalling: Bool = false
    @Published var statusBanner: String? = nil
    @Published var statusIsError: Bool = false

    private var iconCache: [String: NSImage] = [:]
    private var scanAppsTask: Task<Void, Never>?
    private var scanLeftoversTask: Task<Void, Never>?

    private init() {}

    var selectedLeftoverBytes: UInt64 {
        leftovers.filter(\.isSelected).reduce(0) { $0 &+ $1.sizeBytes }
    }

    var totalSelectedRemovalBytes: UInt64 {
        (selectedApp?.sizeBytes ?? 0) &+ selectedLeftoverBytes
    }

    func icon(for app: InstalledAppItem) -> NSImage {
        if let cached = iconCache[app.url.path] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: app.url.path)
        img.size = NSSize(width: 28, height: 28)
        iconCache[app.url.path] = img
        return img
    }

    func loadInstalledApps(forceRefresh: Bool = false) {
        if !forceRefresh && !apps.isEmpty { return }
        scanAppsTask?.cancel()
        isLoadingApps = true

        scanAppsTask = Task {
            let discovered = await Task.detached(priority: .userInitiated) {
                Self.discoverApplications()
            }.value

            guard !Task.isCancelled else { return }
            apps = discovered
            isLoadingApps = false
            if let current = selectedApp,
               let refreshed = discovered.first(where: { $0.id == current.id }) {
                selectedApp = refreshed
            } else if selectedApp == nil, let first = discovered.first {
                selectApp(first)
            }
        }
    }

    func selectApp(_ app: InstalledAppItem) {
        selectedApp = app
        leftovers = []
        statusBanner = nil
        scanLeftoversTask?.cancel()
        isScanningLeftovers = true

        scanLeftoversTask = Task {
            let found = await Task.detached(priority: .userInitiated) {
                Self.findLeftovers(for: app)
            }.value

            guard !Task.isCancelled else { return }
            leftovers = found
            isScanningLeftovers = false
        }
    }

    func toggleLeftover(_ id: String) {
        guard let idx = leftovers.firstIndex(where: { $0.id == id }) else { return }
        leftovers[idx].isSelected.toggle()
    }

    func setAllLeftovers(selected: Bool) {
        for idx in leftovers.indices {
            leftovers[idx].isSelected = selected
        }
    }

    func uninstallSelectedApp(permanent: Bool) {
        guard let app = selectedApp, !isUninstalling else { return }
        if app.bundleID == Bundle.main.bundleIdentifier {
            statusIsError = true
            statusBanner = "Quit SYSPULSE before removing SYSPULSE.app itself."
            return
        }

        isUninstalling = true
        statusBanner = nil
        let selectedItems = leftovers.filter(\.isSelected)
        let requireTouchID = ThemeManager.shared.requireTouchIDForAdmin

        Task {
            if permanent {
                let auth = await AdminPrivilegeManager.authenticate(
                    reason: "Authenticate to permanently uninstall \(app.name) and \(selectedItems.count) leftover item(s).",
                    enabled: requireTouchID
                )
                if case .failure(let err) = auth {
                    isUninstalling = false
                    statusIsError = true
                    statusBanner = err.localizedDescription
                    return
                }
            }

            // Gracefully terminate the app if it is currently running
            if let bundleID = app.bundleID {
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                for instance in running {
                    instance.terminate()
                }
                if !running.isEmpty {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                }
            }

            // Try user-level removal first (Trash or permanent delete)
            let userAttempt = await Task.detached(priority: .userInitiated) {
                var appRemoved = false
                var appNeedsElevation = false
                var removedLeftoverIDs = Set<String>()
                var freedBytes: UInt64 = 0

                do {
                    if permanent {
                        try StorageHelper.removePermanently(app.url)
                    } else {
                        try StorageHelper.moveToTrash(app.url)
                    }
                    appRemoved = true
                    freedBytes &+= app.sizeBytes
                } catch {
                    appNeedsElevation = true
                }

                for item in selectedItems {
                    do {
                        if permanent {
                            try StorageHelper.removePermanently(item.url)
                        } else {
                            try StorageHelper.moveToTrash(item.url)
                        }
                        removedLeftoverIDs.insert(item.id)
                        freedBytes &+= item.sizeBytes
                    } catch {
                        // Skip locked or missing leftover
                    }
                }
                return (appRemoved, appNeedsElevation, removedLeftoverIDs, freedBytes)
            }.value

            var appRemoved = userAttempt.0
            var totalFreed = userAttempt.3
            let removedLeftoverIDs = userAttempt.2

            // Elevate via Touch ID + admin prompt if /Applications bundle was root-owned
            if !appRemoved && userAttempt.1 {
                let escapedPath = app.url.path.replacingOccurrences(of: "'", with: "'\\''")
                let cmd: String
                if permanent {
                    cmd = "rm -rf '\(escapedPath)'"
                } else {
                    let trashPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
                        .replacingOccurrences(of: "'", with: "'\\''")
                    let destName = "\(app.url.deletingPathExtension().lastPathComponent) \(Int(Date().timeIntervalSince1970)).app"
                        .replacingOccurrences(of: "'", with: "'\\''")
                    cmd = "mv '\(escapedPath)' '\(trashPath)/\(destName)'"
                }

                let adminRes = await AdminPrivilegeManager.runPrivilegedShell(
                    cmd,
                    reason: "Remove \(app.name) from \(app.url.deletingLastPathComponent().path)",
                    requireTouchID: requireTouchID && !permanent
                )
                switch adminRes {
                case .success:
                    appRemoved = true
                    totalFreed &+= app.sizeBytes
                case .failure(let err):
                    isUninstalling = false
                    statusIsError = true
                    statusBanner = err.localizedDescription
                    leftovers.removeAll { removedLeftoverIDs.contains($0.id) }
                    return
                }
            }

            isUninstalling = false
            if appRemoved {
                apps.removeAll { $0.id == app.id }
                leftovers = []
                selectedApp = apps.first
                if let next = selectedApp {
                    selectApp(next)
                }
                statusIsError = false
                let verb = permanent ? "Permanently uninstalled" : "Moved to Trash"
                statusBanner = "\(verb) \(app.name) + \(removedLeftoverIDs.count) leftover(s), freeing \(PulseFormat.bytes(totalFreed))."
            } else {
                statusIsError = true
                statusBanner = "Could not remove \(app.name)."
            }
        }
    }

    // MARK: - Discovery & Leftover Scanner

    nonisolated private static func discoverApplications() -> [InstalledAppItem] {
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let roots: [(url: URL, isUser: Bool)] = [
            (URL(fileURLWithPath: "/Applications"), false),
            (homeApps, true)
        ]

        var appURLs: [(url: URL, isUser: Bool)] = []
        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(
                at: root.url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    appURLs.append((entry, root.isUser))
                } else {
                    let rv = try? entry.resourceValues(forKeys: [.isDirectoryKey])
                    if rv?.isDirectory == true,
                       entry.lastPathComponent != "Utilities",
                       let subEntries = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for sub in subEntries where sub.pathExtension.lowercased() == "app" {
                            appURLs.append((sub, root.isUser))
                        }
                    }
                }
            }
        }

        var items: [InstalledAppItem] = []
        items.reserveCapacity(appURLs.count)

        for (url, isUser) in appURLs {
            let bundle = Bundle(url: url)
            let info = bundle?.infoDictionary
            let displayName = (info?["CFBundleDisplayName"] as? String)
                ?? (info?["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let bundleID = bundle?.bundleIdentifier
            let version = (info?["CFBundleShortVersionString"] as? String)
                ?? (info?["CFBundleVersion"] as? String)
                ?? "—"
            let size = StorageHelper.itemSize(at: url)

            items.append(InstalledAppItem(
                id: url.path,
                name: displayName,
                bundleID: bundleID,
                version: version,
                url: url,
                sizeBytes: size,
                isInUserApplications: isUser
            ))
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    nonisolated private static func findLeftovers(for app: InstalledAppItem) -> [AppLeftoverItem] {
        let fm = FileManager.default
        let library = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")

        let searchLocations: [(category: String, url: URL)] = [
            ("App Support", library.appendingPathComponent("Application Support")),
            ("Preferences", library.appendingPathComponent("Preferences")),
            ("ByHost Prefs", library.appendingPathComponent("Preferences/ByHost")),
            ("Caches", library.appendingPathComponent("Caches")),
            ("Containers", library.appendingPathComponent("Containers")),
            ("Group Containers", library.appendingPathComponent("Group Containers")),
            ("Saved State", library.appendingPathComponent("Saved Application State")),
            ("HTTP Storages", library.appendingPathComponent("HTTPStorages")),
            ("WebKit Data", library.appendingPathComponent("WebKit")),
            ("Logs", library.appendingPathComponent("Logs")),
            ("App Scripts", library.appendingPathComponent("Application Scripts")),
            ("Launch Agents", library.appendingPathComponent("LaunchAgents"))
        ]

        let bundleIDLower = app.bundleID?.lowercased()
        let appNameClean = app.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let urlNameClean = app.url.deletingPathExtension().lastPathComponent.lowercased()

        // Extract meaningful developer/product tokens from bundle ID (e.g. com.adobe.PremierePro -> adobe, premierepro)
        let bundleTail: String? = bundleIDLower.flatMap { bid in
            let parts = bid.split(separator: ".")
            return parts.count >= 3 ? String(parts.dropFirst(2).joined(separator: ".")) : nil
        }

        var results: [AppLeftoverItem] = []
        var seenPaths = Set<String>()

        for loc in searchLocations {
            guard let children = try? fm.contentsOfDirectory(
                at: loc.url,
                includingPropertiesForKeys: nil,
                options: []
            ) else { continue }

            for child in children {
                let fileName = child.lastPathComponent
                let lower = fileName.lowercased()
                if lower == ".ds_store" { continue }
                if seenPaths.contains(child.path) { continue }

                if matchesApp(
                    entryNameLower: lower,
                    bundleIDLower: bundleIDLower,
                    bundleTail: bundleTail,
                    appNameClean: appNameClean,
                    urlNameClean: urlNameClean
                ) {
                    seenPaths.insert(child.path)
                    let size = StorageHelper.itemSize(at: child)
                    results.append(AppLeftoverItem(
                        id: child.path,
                        category: loc.category,
                        name: fileName,
                        url: child,
                        sizeBytes: size,
                        isSelected: true
                    ))
                }
            }
        }

        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    nonisolated private static func matchesApp(
        entryNameLower: String,
        bundleIDLower: String?,
        bundleTail: String?,
        appNameClean: String,
        urlNameClean: String
    ) -> Bool {
        if let bid = bundleIDLower, !bid.isEmpty {
            if entryNameLower == bid ||
                entryNameLower.hasPrefix(bid + ".") ||
                entryNameLower.hasPrefix(bid + "-") ||
                entryNameLower.contains("." + bid) {
                return true
            }
        }

        if let tail = bundleTail, tail.count >= 5 {
            if entryNameLower == tail || entryNameLower.contains("." + tail) {
                return true
            }
        }

        let nameCandidates = Set([appNameClean, urlNameClean]).filter { $0.count >= 4 }
        for candidate in nameCandidates {
            if entryNameLower == candidate ||
                entryNameLower == "\(candidate).plist" ||
                entryNameLower.hasPrefix("\(candidate).") ||
                entryNameLower.hasPrefix("\(candidate) ") {
                return true
            }
        }

        return false
    }
}
