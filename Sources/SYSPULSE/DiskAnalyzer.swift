import AppKit
import Darwin
import Foundation

@MainActor
final class DiskAnalyzer: ObservableObject {
    static let shared = DiskAnalyzer()

    @Published var volumes: [DiskVolumeInfo] = []
    @Published var selectedVolume: DiskVolumeInfo? = nil
    @Published var rootNode: DiskNode? = nil
    @Published var navigationStack: [DiskNode] = []
    @Published var isScanning: Bool = false
    @Published var scannedItemsCount: Int = 0
    @Published var scannedBytes: UInt64 = 0
    @Published var statusBanner: String? = nil
    @Published var statusIsError: Bool = false

    private var scanTask: Task<Void, Never>?

    private init() {}

    var currentNode: DiskNode? {
        navigationStack.last ?? rootNode
    }

    var displayChildren: [DiskNode] {
        currentNode?.children ?? []
    }

    func refreshVolumes() {
        let hideDMG = ThemeManager.shared.hideReadOnlyDiskImages
        let currentVolumes = SystemMonitor.shared.snapshot.volumes
        if !currentVolumes.isEmpty {
            volumes = currentVolumes
        } else {
            volumes = Self.discoverVolumes(hideReadOnlyDiskImages: hideDMG)
        }
        if let sel = selectedVolume, volumes.contains(where: { $0.id == sel.id }) {
            return
        }
        if let first = volumes.first {
            selectVolume(first)
        }
    }

    func selectVolume(_ volume: DiskVolumeInfo) {
        selectedVolume = volume
        scanVolume(volume)
    }

    func rescanCurrentVolume() {
        guard let vol = selectedVolume else { return }
        scanVolume(vol)
    }

    func scanVolume(_ volume: DiskVolumeInfo) {
        scanTask?.cancel()
        rootNode = nil
        navigationStack = []
        scannedItemsCount = 0
        scannedBytes = 0
        statusBanner = nil
        isScanning = true

        let rootURL = URL(fileURLWithPath: volume.mountPath)
        let rootName = volume.name

        let onProgress: @Sendable (Int, UInt64) -> Void = { [weak self] items, bytes in
            Task { @MainActor [weak self] in
                self?.scannedItemsCount = items
                self?.scannedBytes = bytes
            }
        }

        scanTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) {
                Self.scanDirectoryTree(
                    rootURL: rootURL,
                    displayName: rootName,
                    onProgress: onProgress
                )
            }.value

            guard !Task.isCancelled, let self else { return }
            self.rootNode = built
            self.navigationStack = built.map { [$0] } ?? []
            self.isScanning = false
        }
    }

    func drillInto(_ node: DiskNode) {
        guard node.isDirectory, !node.children.isEmpty else { return }
        navigationStack.append(node)
    }

    func navigateToBreadcrumb(index: Int) {
        guard index >= 0 && index < navigationStack.count else { return }
        navigationStack = Array(navigationStack.prefix(index + 1))
    }

    func navigateUp() {
        guard navigationStack.count > 1 else { return }
        navigationStack.removeLast()
    }

    func revealInFinder(_ node: DiskNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func canSafelyTrash(_ node: DiskNode) -> Bool {
        let path = node.url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let protected: Set<String> = [
            "/", "/System", "/usr", "/bin", "/sbin", "/private", "/Library",
            "/Applications", "/Users", "/Volumes", home,
            "\(home)/Library", "\(home)/Desktop", "\(home)/Documents",
            "\(home)/Downloads", "\(home)/Pictures", "\(home)/Movies", "\(home)/Music"
        ]
        if protected.contains(path) || path.hasPrefix("/System/") {
            return false
        }
        return true
    }

    func moveToTrash(_ node: DiskNode) {
        guard canSafelyTrash(node) else {
            statusIsError = true
            statusBanner = "Protected system or root directory cannot be trashed from Disk Analyzer."
            return
        }

        do {
            try StorageHelper.moveToTrash(node.url)
            pruneNodeFromTree(targetID: node.id, removedBytes: node.sizeBytes)
            statusIsError = false
            statusBanner = "Moved \(node.name) (\(PulseFormat.bytes(node.sizeBytes))) to Trash."
        } catch {
            statusIsError = true
            statusBanner = "Could not move \(node.name) to Trash: \(error.localizedDescription)"
        }
    }

    private func pruneNodeFromTree(targetID: String, removedBytes: UInt64) {
        func prune(_ node: DiskNode) -> DiskNode? {
            if node.id == targetID { return nil }
            let newChildren = node.children.compactMap { prune($0) }
            if newChildren.count != node.children.count || zip(newChildren, node.children).contains(where: { $0.sizeBytes != $1.sizeBytes }) {
                let updatedSize = node.sizeBytes > removedBytes ? node.sizeBytes - removedBytes : 0
                return DiskNode(
                    id: node.id,
                    name: node.name,
                    url: node.url,
                    sizeBytes: updatedSize,
                    isDirectory: node.isDirectory,
                    childCount: newChildren.count,
                    children: newChildren
                )
            }
            return node
        }

        if let root = rootNode {
            rootNode = prune(root)
        }
        navigationStack = navigationStack.compactMap { prune($0) }
    }

    // MARK: - APFS-Safe Fast Scanner

    nonisolated private static func scanDirectoryTree(
        rootURL: URL,
        displayName: String,
        onProgress: @escaping @Sendable (Int, UInt64) -> Void
    ) -> DiskNode? {
        var rootStat = stat()
        guard lstat(rootURL.path, &rootStat) == 0 else { return nil }
        let rootDev = rootStat.st_dev
        let isSystemRoot = (rootURL.standardizedFileURL.path == "/")

        var itemCount = 0
        var totalBytes: UInt64 = 0
        var lastReportTime = CFAbsoluteTimeGetCurrent()

        func scanFolder(url: URL, name: String, depth: Int) -> DiskNode? {
            if Task.isCancelled { return nil }

            let fm = FileManager.default
            let keys: [URLResourceKey] = [
                .isDirectoryKey,
                .isSymbolicLinkKey,
                .isPackageKey,
                .totalFileAllocatedSizeKey,
                .fileSizeKey
            ]

            guard let entries = try? fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: keys,
                options: []
            ) else {
                return DiskNode(
                    id: url.path,
                    name: name,
                    url: url,
                    sizeBytes: 0,
                    isDirectory: true,
                    childCount: 0,
                    children: []
                )
            }

            var children: [DiskNode] = []
            var folderSize: UInt64 = 0

            for childURL in entries {
                if Task.isCancelled { return nil }
                let childName = childURL.lastPathComponent
                let childPath = childURL.path

                if isSystemRoot {
                    if childPath == "/System/Volumes" ||
                        childPath == "/Volumes" ||
                        childPath == "/dev" ||
                        childPath == "/.vol" ||
                        childPath == "/net" ||
                        childPath == "/home" {
                        continue
                    }
                }

                guard let rv = try? childURL.resourceValues(forKeys: Set(keys)) else { continue }
                if rv.isSymbolicLink == true {
                    let sz = UInt64(max(0, rv.fileSize ?? 0))
                    folderSize &+= sz
                    continue
                }

                if rv.isDirectory == true {
                    var childStat = stat()
                    if lstat(childPath, &childStat) == 0 && childStat.st_dev != rootDev {
                        continue
                    }

                    // Treat .app / .framework / .xcodeproj packages cleanly as leaf sizes below depth 2 unless user drills in
                    let subNode: DiskNode?
                    if rv.isPackage == true && depth >= 1 {
                        let pkgSize = StorageHelper.itemSize(at: childURL)
                        itemCount += 1
                        totalBytes &+= pkgSize
                        subNode = DiskNode(
                            id: childPath,
                            name: childName,
                            url: childURL,
                            sizeBytes: pkgSize,
                            isDirectory: false,
                            childCount: 0,
                            children: []
                        )
                    } else if depth < 5 {
                        subNode = scanFolder(url: childURL, name: childName, depth: depth + 1)
                    } else {
                        let deepSize = StorageHelper.itemSize(at: childURL)
                        itemCount += 1
                        totalBytes &+= deepSize
                        subNode = DiskNode(
                            id: childPath,
                            name: childName,
                            url: childURL,
                            sizeBytes: deepSize,
                            isDirectory: true,
                            childCount: 0,
                            children: []
                        )
                    }

                    if let subNode {
                        folderSize &+= subNode.sizeBytes
                        children.append(subNode)
                    }
                } else {
                    let bytes = UInt64(max(0, rv.totalFileAllocatedSize ?? rv.fileSize ?? 0))
                    folderSize &+= bytes
                    itemCount += 1
                    totalBytes &+= bytes

                    // Keep larger files directly inspectable in folder view
                    if depth <= 4 {
                        children.append(DiskNode(
                            id: childPath,
                            name: childName,
                            url: childURL,
                            sizeBytes: bytes,
                            isDirectory: false,
                            childCount: 0,
                            children: []
                        ))
                    }
                }

                let now = CFAbsoluteTimeGetCurrent()
                if now - lastReportTime >= 0.12 {
                    lastReportTime = now
                    onProgress(itemCount, totalBytes)
                }
            }

            let sorted = children.sorted { $0.sizeBytes > $1.sizeBytes }
            // Keep top 120 entries per folder so UI & memory stay ultra-snappy
            let capped = Array(sorted.prefix(120))
            return DiskNode(
                id: url.path,
                name: name,
                url: url,
                sizeBytes: folderSize,
                isDirectory: true,
                childCount: sorted.count,
                children: capped
            )
        }

        let result = scanFolder(url: rootURL, name: displayName, depth: 0)
        onProgress(itemCount, totalBytes)
        return result
    }

    nonisolated private static func discoverVolumes(hideReadOnlyDiskImages: Bool) -> [DiskVolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
            .volumeIsReadOnlyKey,
            .volumeLocalizedFormatDescriptionKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else { return [] }

        var list: [DiskVolumeInfo] = []
        for url in urls {
            guard let rv = try? url.resourceValues(forKeys: Set(keys)),
                  let total = rv.volumeTotalCapacity, total > 0 else { continue }
            let isInternal = rv.volumeIsInternal ?? false
            let isReadOnly = rv.volumeIsReadOnly ?? false
            if hideReadOnlyDiskImages && isReadOnly && !isInternal { continue }
            let free = UInt64(max(0, rv.volumeAvailableCapacity ?? 0))
            list.append(DiskVolumeInfo(
                name: rv.volumeName ?? url.lastPathComponent,
                mountPath: url.path,
                fileSystem: rv.volumeLocalizedFormatDescription ?? "APFS",
                totalBytes: UInt64(total),
                freeBytes: free,
                isInternal: isInternal,
                isRemovable: rv.volumeIsRemovable ?? false,
                isReadOnly: isReadOnly
            ))
        }
        return list.sorted { lhs, rhs in
            if lhs.isInternal != rhs.isInternal { return lhs.isInternal }
            return lhs.totalBytes > rhs.totalBytes
        }
    }
}
