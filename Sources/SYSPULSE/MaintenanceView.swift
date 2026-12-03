import AppKit
import Charts
import SwiftUI

struct MaintenanceView: View {
    @ObservedObject var theme: ThemeManager
    @StateObject private var cleaner = CleanerEngine.shared
    @StateObject private var uninstaller = AppUninstaller.shared
    @StateObject private var analyzer = DiskAnalyzer.shared

    var body: some View {
        let palette = theme.palette

        VStack(spacing: 10) {
            // Sub-Navigation Bar for Maintenance Tools
            HStack(spacing: 6) {
                ForEach(MaintenanceToolTab.allCases) { tab in
                    let active = theme.selectedMaintenanceTool == tab
                    Button {
                        theme.selectedMaintenanceTool = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(
                            active
                                ? palette.primaryAccent.opacity(0.22)
                                : Color.white.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(active ? palette.primaryAccent.opacity(0.6) : Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .foregroundStyle(active ? palette.primaryAccent : .secondary)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(CrispPlainButtonStyle())
                }
            }
            .padding(6)
            .background(palette.cardBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(palette.cardBorder, lineWidth: 1)
            )

            // Tool Content
            Group {
                switch theme.selectedMaintenanceTool {
                case .deepClean:
                    DeepCleanToolView(cleaner: cleaner, palette: palette)
                case .uninstaller:
                    AppUninstallerToolView(uninstaller: uninstaller, palette: palette)
                case .optimize:
                    SystemOptimizeToolView(cleaner: cleaner, theme: theme, palette: palette)
                case .diskAnalyzer:
                    DiskAnalyzerToolView(analyzer: analyzer, palette: palette)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 1. Deep Clean View

private struct DeepCleanToolView: View {
    @ObservedObject var cleaner: CleanerEngine
    let palette: PulseThemePalette

    @State private var previewCategoryKind: CleanCategoryKind? = nil
    @State private var showCleanConfirm = false

    var body: some View {
        VStack(spacing: 10) {
            // Summary & Action Header
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cleaner.categories.isEmpty ? "DEEP CLEAN" : "RECLAIMABLE SPACE")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(PulseFormat.bytes(cleaner.selectedReclaimableBytes))
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .foregroundStyle(cleaner.selectedReclaimableBytes > 0 ? palette.primaryAccent : .primary)
                        if cleaner.totalReclaimableBytes > 0 {
                            Text("of \(PulseFormat.bytes(cleaner.totalReclaimableBytes)) found")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(cleaner.scanSummary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        cleaner.runSmartScan()
                    } label: {
                        HStack(spacing: 5) {
                            if cleaner.isScanning {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "magnifyingglass.circle.fill")
                            }
                            Text(cleaner.isScanning ? "Scanning…" : "Smart Scan")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.14), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(CrispPlainButtonStyle())
                    .disabled(cleaner.isScanning || cleaner.isCleaning)

                    Button {
                        showCleanConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            if cleaner.isCleaning {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(cleaner.isCleaning ? "Cleaning…" : "Clean Selected")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            cleaner.selectedItemCount > 0 ? palette.primaryAccent : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .foregroundStyle(cleaner.selectedItemCount > 0 ? Color.black.opacity(0.9) : .secondary)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(CrispPlainButtonStyle())
                    .disabled(cleaner.selectedItemCount == 0 || cleaner.isScanning || cleaner.isCleaning)
                }
            }
            .padding(12)
            .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))

            if let banner = cleaner.lastActionBanner {
                MaintenanceStatusBanner(
                    text: banner,
                    isError: cleaner.lastActionIsError,
                    palette: palette,
                    onDismiss: { cleaner.lastActionBanner = nil }
                )
            }

            if cleaner.categories.isEmpty && !cleaner.isScanning {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 30))
                        .foregroundStyle(palette.primaryAccent.opacity(0.85))
                    Text("Safe Mac Cleanup Ready")
                        .font(.system(size: 14, weight: .bold))
                    Text("Click Smart Scan to inspect App Caches, Logs, Trash, 30+ day Downloads, and Adobe/DaVinci/Xcode Render Caches.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.cardBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                        ForEach(cleaner.categories) { cat in
                            HStack(spacing: 10) {
                                Button {
                                    cleaner.toggleCategory(cat.kind)
                                } label: {
                                    Image(systemName: cat.isSelected ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 15))
                                        .foregroundStyle(cat.isSelected ? palette.primaryAccent : .secondary)
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(CrispPlainButtonStyle())
                                .disabled(cat.items.isEmpty)

                                Image(systemName: cat.kind.symbol)
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.primaryAccent)
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(cat.kind.rawValue)
                                            .font(.system(size: 12, weight: .semibold))
                                        Text("\(cat.items.count) items")
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.white.opacity(0.08), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(cat.kind.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if !cat.items.isEmpty {
                                    Button {
                                        previewCategoryKind = cat.kind
                                    } label: {
                                        Text("Preview Files")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                                            .foregroundStyle(palette.primaryAccent)
                                            .contentShape(RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(CrispPlainButtonStyle())
                                }

                                Text(PulseFormat.bytes(cat.selectedBytes))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .frame(width: 74, alignment: .trailing)
                            }
                            .padding(10)
                            .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.cardBorder, lineWidth: 1))
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "Clean \(cleaner.selectedItemCount) Selected Items (\(PulseFormat.bytes(cleaner.selectedReclaimableBytes)))?",
            isPresented: $showCleanConfirm,
            titleVisibility: .visible
        ) {
            Button("Move to Trash (Safe)") {
                cleaner.cleanSelected(permanent: false)
            }
            Button("Delete Permanently", role: .destructive) {
                cleaner.cleanSelected(permanent: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Critical macOS system directories and active LUT/template folders are always protected.")
        }
        .sheet(item: $previewCategoryKind) { kind in
            CleanPreviewSheet(cleaner: cleaner, kind: kind, palette: palette)
        }
    }
}

private struct CleanPreviewSheet: View {
    @ObservedObject var cleaner: CleanerEngine
    let kind: CleanCategoryKind
    let palette: PulseThemePalette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let category = cleaner.categories.first(where: { $0.kind == kind })
        let items = category?.items ?? []

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(kind.rawValue, systemImage: kind.symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.primaryAccent)
                Spacer()
                Text("\(items.count) items · \(PulseFormat.bytes(category?.selectedBytes ?? 0)) selected")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            Divider()

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Button {
                                cleaner.toggleItem(category: kind, itemID: item.id)
                            } label: {
                                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(item.isSelected ? palette.primaryAccent : .secondary)
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(CrispPlainButtonStyle())

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Text(item.url.path)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            } label: {
                                Image(systemName: "folder")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                            .help("Reveal in Finder")

                            Text(PulseFormat.bytes(item.sizeBytes))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .frame(width: 70, alignment: .trailing)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 560, height: 420)
        .preferredColorScheme(.dark)
    }
}

// MARK: - 2. Complete App Uninstaller View

private struct AppUninstallerToolView: View {
    @ObservedObject var uninstaller: AppUninstaller
    let palette: PulseThemePalette

    @State private var searchText: String = ""
    @State private var showUninstallConfirm = false

    private var filteredApps: [InstalledAppItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return uninstaller.apps }
        return uninstaller.apps.filter {
            $0.name.lowercased().contains(q) || ($0.bundleID?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            if let banner = uninstaller.statusBanner {
                MaintenanceStatusBanner(
                    text: banner,
                    isError: uninstaller.statusIsError,
                    palette: palette,
                    onDismiss: { uninstaller.statusBanner = nil }
                )
            }

            HStack(spacing: 10) {
                // Left Pane: Installed Apps
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("Search apps…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                        Button {
                            uninstaller.loadInstalledApps(forceRefresh: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(CrispPlainButtonStyle())
                        .help("Refresh Applications")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))

                    if uninstaller.isLoadingApps {
                        Spacer()
                        ProgressView("Scanning Applications…")
                            .controlSize(.small)
                        Spacer()
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 3) {
                                ForEach(filteredApps) { app in
                                    let selected = uninstaller.selectedApp?.id == app.id
                                    Button {
                                        uninstaller.selectApp(app)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(nsImage: uninstaller.icon(for: app))
                                                .resizable()
                                                .frame(width: 24, height: 24)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(app.name)
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .lineLimit(1)
                                                Text("v\(app.version)")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Text(PulseFormat.bytes(app.sizeBytes, decimals: 0))
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            selected ? palette.primaryAccent.opacity(0.20) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 7)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7)
                                                .stroke(selected ? palette.primaryAccent.opacity(0.5) : Color.clear, lineWidth: 1)
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    .buttonStyle(CrispPlainButtonStyle())
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .frame(width: 255)
                .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))

                // Right Pane: Selected App + Leftovers
                VStack(alignment: .leading, spacing: 10) {
                    if let app = uninstaller.selectedApp {
                        HStack(spacing: 10) {
                            Image(nsImage: uninstaller.icon(for: app))
                                .resizable()
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(.system(size: 14, weight: .bold))
                                Text(app.bundleID ?? app.url.path)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(PulseFormat.bytes(uninstaller.totalSelectedRemovalBytes))
                                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    .foregroundStyle(palette.primaryAccent)
                                Text("Total to free")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider().opacity(0.4)

                        HStack {
                            Text("LEFTOVER FILES (\(uninstaller.leftovers.count))")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !uninstaller.leftovers.isEmpty {
                                Button("All") { uninstaller.setAllLeftovers(selected: true) }
                                    .buttonStyle(CrispPlainButtonStyle())
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.primaryAccent)
                                Text("·").foregroundStyle(.tertiary)
                                Button("None") { uninstaller.setAllLeftovers(selected: false) }
                                    .buttonStyle(CrispPlainButtonStyle())
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if uninstaller.isScanningLeftovers {
                            Spacer()
                            HStack {
                                Spacer()
                                ProgressView("Scanning ~/Library leftovers…")
                                    .controlSize(.small)
                                Spacer()
                            }
                            Spacer()
                        } else if uninstaller.leftovers.isEmpty {
                            Spacer()
                            HStack {
                                Spacer()
                                Text("No hidden ~/Library leftovers found for \(app.name).")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            Spacer()
                        } else {
                            ScrollView(.vertical, showsIndicators: true) {
                                LazyVStack(spacing: 4) {
                                    ForEach(uninstaller.leftovers) { item in
                                        HStack(spacing: 8) {
                                            Button {
                                                uninstaller.toggleLeftover(item.id)
                                            } label: {
                                                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                                    .foregroundStyle(item.isSelected ? palette.primaryAccent : .secondary)
                                                    .frame(width: 20, height: 20)
                                            }
                                            .buttonStyle(CrispPlainButtonStyle())

                                            Text(item.category)
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.white.opacity(0.08), in: Capsule())
                                                .foregroundStyle(.secondary)

                                            Text(item.name)
                                                .font(.system(size: 11))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .help(item.url.path)

                                            Spacer()

                                            Text(PulseFormat.bytes(item.sizeBytes))
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 4)
                                        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                            }
                        }

                        HStack {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([app.url])
                            } label: {
                                Label("Reveal App", systemImage: "folder")
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(CrispPlainButtonStyle())

                            Spacer()

                            Button {
                                showUninstallConfirm = true
                            } label: {
                                HStack(spacing: 5) {
                                    if uninstaller.isUninstalling {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "trash.fill")
                                    }
                                    Text(uninstaller.isUninstalling ? "Uninstalling…" : "Uninstall Completely")
                                        .font(.system(size: 11.5, weight: .bold))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(palette.alertColor, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(.white)
                                .contentShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                            .disabled(uninstaller.isUninstalling)
                        }
                    } else {
                        Spacer()
                        HStack {
                            Spacer()
                            Text("Select an app to inspect its leftover files.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        Spacer()
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))
            }
        }
        .onAppear {
            uninstaller.loadInstalledApps()
        }
        .confirmationDialog(
            "Uninstall \(uninstaller.selectedApp?.name ?? "App") Completely?",
            isPresented: $showUninstallConfirm,
            titleVisibility: .visible
        ) {
            Button("Move App & Selected Leftovers to Trash") {
                uninstaller.uninstallSelectedApp(permanent: false)
            }
            Button("Delete Permanently", role: .destructive) {
                uninstaller.uninstallSelectedApp(permanent: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = uninstaller.leftovers.filter(\.isSelected).count
            Text("Removes the app bundle and \(count) selected leftover item(s) totaling \(PulseFormat.bytes(uninstaller.totalSelectedRemovalBytes)).")
        }
    }
}

// MARK: - 3. System Optimize View

private struct SystemOptimizeToolView: View {
    @ObservedObject var cleaner: CleanerEngine
    @ObservedObject var theme: ThemeManager
    let palette: PulseThemePalette

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SYSTEM OPTIMIZE")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(palette.primaryAccent)
                        Text("4 instant password-free optimizations + optional 1-prompt RAM & mDNS purge.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        cleaner.runAllSafeOptimizations()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.fill")
                            Text("Quick Optimize (No Password)")
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(palette.primaryAccent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .foregroundStyle(Color.black.opacity(0.9))
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(CrispPlainButtonStyle())
                }
                .padding(12)
                .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))

                if let banner = cleaner.lastActionBanner {
                    MaintenanceStatusBanner(
                        text: banner,
                        isError: cleaner.lastActionIsError,
                        palette: palette,
                        onDismiss: { cleaner.lastActionBanner = nil }
                    )
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(OptimizeTaskKind.allCases) { kind in
                        let status = cleaner.optimizeStates[kind] ?? .idle
                        OptimizeCardView(kind: kind, status: status, palette: palette) {
                            cleaner.runOptimizeTask(kind)
                        }
                    }
                }

                // Broken Login Agents Inspector
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("ORPHANED LAUNCH AGENTS", systemImage: "exclamationmark.arrow.circlepath")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(palette.warningColor)
                        Spacer()
                        Button {
                            cleaner.scanBrokenAgentsOnly()
                        } label: {
                            Text("Scan Agents")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(CrispPlainButtonStyle())

                        if !cleaner.brokenLoginItems.isEmpty {
                            Button {
                                cleaner.removeSelectedBrokenLoginItems()
                            } label: {
                                Text("Trash Selected")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(palette.warningColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
                                    .foregroundStyle(palette.warningColor)
                                    .contentShape(RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                        }
                    }

                    if cleaner.brokenLoginItems.isEmpty {
                        Text("No broken user LaunchAgents detected in ~/Library/LaunchAgents.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(cleaner.brokenLoginItems) { item in
                            HStack(spacing: 8) {
                                Button {
                                    cleaner.toggleBrokenLoginItem(item.id)
                                } label: {
                                    Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(item.isSelected ? palette.warningColor : .secondary)
                                        .frame(width: 20, height: 20)
                                }
                                .buttonStyle(CrispPlainButtonStyle())

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.label)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Missing target: \(item.missingExecutable)")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(6)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .padding(12)
                .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))
            }
        }
        .onAppear {
            cleaner.scanBrokenAgentsOnly()
        }
    }
}

private struct OptimizeCardView: View {
    let kind: OptimizeTaskKind
    let status: OptimizeTaskStatus
    let palette: PulseThemePalette
    let onRun: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: kind.symbol)
                    .font(.system(size: 16))
                    .foregroundStyle(palette.primaryAccent)
                Spacer()
                if kind.requiresAdmin {
                    Label("1× Admin", systemImage: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .foregroundStyle(.secondary)
                } else {
                    Label("Instant", systemImage: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.okColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(palette.okColor)
                }
            }

            Text(kind.rawValue)
                .font(.system(size: 12.5, weight: .bold))
            Text(kind.subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 4)

            HStack {
                statusLabel
                Spacer()
                Button(action: onRun) {
                    HStack(spacing: 4) {
                        if case .running = status {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Run")
                                .font(.system(size: 11, weight: .bold))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(palette.primaryAccent.opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
                    .foregroundStyle(palette.primaryAccent)
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(CrispPlainButtonStyle())
                .disabled({
                    if case .running = status { return true }
                    return false
                }())
            }
        }
        .padding(12)
        .frame(height: 142)
        .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch status {
        case .idle:
            Text("Ready")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
        case .running:
            Text("Running…")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.primaryAccent)
        case .succeeded(let msg):
            Label(msg, systemImage: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.okColor)
                .lineLimit(1)
        case .failed(let msg):
            Label(msg, systemImage: "xmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.alertColor)
                .lineLimit(1)
        }
    }
}

// MARK: - 4. Disk Usage Analyzer View

private struct DiskAnalyzerToolView: View {
    @ObservedObject var analyzer: DiskAnalyzer
    let palette: PulseThemePalette

    @State private var pendingTrashNode: DiskNode? = nil

    var body: some View {
        VStack(spacing: 10) {
            // Volume Selector & Scan Controls
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(analyzer.volumes) { vol in
                            let selected = analyzer.selectedVolume?.id == vol.id
                            Button {
                                analyzer.selectVolume(vol)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: vol.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                                        .font(.system(size: 10.5))
                                    Text(vol.name)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("(\(PulseFormat.decimalBytes(vol.freeBytes, decimals: 0)) free)")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? palette.primaryAccent.opacity(0.22) : Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(selected ? palette.primaryAccent.opacity(0.55) : Color.white.opacity(0.1), lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                        }
                    }
                }

                Button {
                    analyzer.rescanCurrentVolume()
                } label: {
                    HStack(spacing: 4) {
                        if analyzer.isScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(analyzer.isScanning ? "Scanning…" : "Rescan")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(CrispPlainButtonStyle())
            }
            .padding(10)
            .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(palette.cardBorder, lineWidth: 1))

            if let banner = analyzer.statusBanner {
                MaintenanceStatusBanner(
                    text: banner,
                    isError: analyzer.statusIsError,
                    palette: palette,
                    onDismiss: { analyzer.statusBanner = nil }
                )
            }

            if analyzer.isScanning {
                VStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                        .controlSize(.regular)
                    Text("Analyzing \(analyzer.selectedVolume?.name ?? "Drive")…")
                        .font(.system(size: 13, weight: .bold))
                    Text("\(analyzer.scannedItemsCount) items · \(PulseFormat.bytes(analyzer.scannedBytes)) indexed")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.cardBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            } else if let current = analyzer.currentNode {
                // Breadcrumbs + Swift Charts Horizontal Bar Breakdown
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        if analyzer.navigationStack.count > 1 {
                            Button {
                                analyzer.navigateUp()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                    .frame(width: 22, height: 22)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(Array(analyzer.navigationStack.enumerated()), id: \.element.id) { idx, node in
                                    Button(node.name) {
                                        analyzer.navigateToBreadcrumb(index: idx)
                                    }
                                    .buttonStyle(CrispPlainButtonStyle())
                                    .font(.system(size: 11, weight: idx == analyzer.navigationStack.count - 1 ? .bold : .medium))
                                    .foregroundStyle(idx == analyzer.navigationStack.count - 1 ? palette.primaryAccent : .secondary)

                                    if idx < analyzer.navigationStack.count - 1 {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 8.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }

                        Spacer()

                        Text(PulseFormat.bytes(current.sizeBytes))
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.primaryAccent)
                    }

                    let topBars = Array(analyzer.displayChildren.prefix(7))
                    if !topBars.isEmpty {
                        Chart(topBars) { node in
                            BarMark(
                                x: .value("GB", Double(node.sizeBytes) / 1_073_741_824.0),
                                y: .value("Item", node.name)
                            )
                            .foregroundStyle(node.isDirectory ? palette.primaryAccent : palette.secondaryAccent)
                            .cornerRadius(3)
                        }
                        .chartXAxis {
                            AxisMarks { val in
                                AxisValueLabel {
                                    if let gb = val.as(Double.self) {
                                        Text(String(format: "%.1fG", gb))
                                            .font(.system(size: 8.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks { val in
                                AxisValueLabel {
                                    if let name = val.as(String.self) {
                                        Text(name)
                                            .font(.system(size: 9.5))
                                            .lineLimit(1)
                                            .frame(maxWidth: 110, alignment: .trailing)
                                    }
                                }
                            }
                        }
                        .frame(height: CGFloat(max(85, topBars.count * 22)))
                    }
                }
                .padding(10)
                .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))

                // Interactive Children List
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(analyzer.displayChildren) { child in
                            let share = current.sizeBytes > 0
                                ? Double(child.sizeBytes) / Double(current.sizeBytes) * 100.0
                                : 0.0

                            HStack(spacing: 8) {
                                Image(systemName: child.isDirectory ? "folder.fill" : "doc.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(child.isDirectory ? palette.primaryAccent : .secondary)

                                Button {
                                    if child.isDirectory && !child.children.isEmpty {
                                        analyzer.drillInto(child)
                                    }
                                } label: {
                                    HStack {
                                        Text(child.name)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        if child.isDirectory && !child.children.isEmpty {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9))
                                                .foregroundStyle(.tertiary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(CrispPlainButtonStyle())

                                Text(String(format: "%.0f%%", share))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, alignment: .trailing)

                                Text(PulseFormat.bytes(child.sizeBytes))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .frame(width: 68, alignment: .trailing)

                                HStack(spacing: 4) {
                                    Button {
                                        analyzer.revealInFinder(child)
                                    } label: {
                                        Image(systemName: "arrow.up.forward.square")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 20, height: 20)
                                    }
                                    .buttonStyle(CrispPlainButtonStyle())
                                    .help("Reveal in Finder")

                                    if analyzer.canSafelyTrash(child) {
                                        Button {
                                            pendingTrashNode = child
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11))
                                                .foregroundStyle(palette.alertColor.opacity(0.85))
                                                .frame(width: 20, height: 20)
                                        }
                                        .buttonStyle(CrispPlainButtonStyle())
                                        .help("Move to Trash")
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .padding(8)
                .background(palette.cardBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))
            }
        }
        .onAppear {
            analyzer.refreshVolumes()
        }
        .alert(item: $pendingTrashNode) { node in
            Alert(
                title: Text("Move \(node.name) to Trash?"),
                message: Text("This will move \(PulseFormat.bytes(node.sizeBytes)) (\(node.url.path)) to the macOS Trash."),
                primaryButton: .destructive(Text("Move to Trash")) {
                    analyzer.moveToTrash(node)
                },
                secondaryButton: .cancel()
            )
        }
    }
}

// MARK: - Shared Status Banner

private struct MaintenanceStatusBanner: View {
    let text: String
    let isError: Bool
    let palette: PulseThemePalette
    let onDismiss: () -> Void

    var body: some View {
        let tint = isError ? palette.alertColor : palette.okColor
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(2)
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(CrispPlainButtonStyle())
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.primaryAccent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(tint.opacity(0.35), lineWidth: 1))
    }
}
