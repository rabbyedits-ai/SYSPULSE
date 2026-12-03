import AppKit
import Combine
import ServiceManagement
import SwiftUI

struct PulseThemePalette: Equatable {
    let id: AppThemeID
    let displayName: String
    let description: String
    let windowTint: Color
    let cardBackground: Color
    let cardBorder: Color
    let primaryAccent: Color
    let secondaryAccent: Color
    let cpuColor: Color
    let eCoreColor: Color
    let gpuColor: Color
    let ramColor: Color
    let swapColor: Color
    let diskReadColor: Color
    let diskWriteColor: Color
    let netDownColor: Color
    let netUpColor: Color
    let alertColor: Color
    let warningColor: Color
    let okColor: Color
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b, a) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (56, 189, 248, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }

    func toHex() -> String {
        let nsColor = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.systemCyan
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let themeID = "syspulse.themeID"
        static let useCustomAccent = "syspulse.useCustomAccent"
        static let customAccentHex = "syspulse.customAccentHex"
        static let glassOpacity = "syspulse.glassOpacity"
        static let refreshInterval = "syspulse.refreshInterval"
        static let temperatureUnit = "syspulse.temperatureUnit"
        static let memoryMenuFormat = "syspulse.memoryMenuFormat"
        static let showDockIcon = "syspulse.showDockIcon"
        static let menuBarItems = "syspulse.menuBarItems"
        static let menuBarColorMode = "syspulse.menuBarColorMode"
        static let menuBarSpacing = "syspulse.menuBarSpacing"
        static let menuBarShowDividers = "syspulse.menuBarShowDividers"
        static let menuBarNetworkFormat = "syspulse.menuBarNetworkFormat"
        static let visibleCards = "syspulse.visibleCards"
        static let hideReadOnlyDiskImages = "syspulse.hideReadOnlyDiskImages"
        static let alertsEnabled = "syspulse.alertsEnabled"
        static let cpuAlertThreshold = "syspulse.cpuAlertThreshold"
        static let ramAlertThreshold = "syspulse.ramAlertThreshold"
        static let tempAlertThreshold = "syspulse.tempAlertThreshold"
        static let processSortKey = "syspulse.processSortKey"
        static let processSortDescending = "syspulse.processSortDescending"
        static let requireTouchIDForAdmin = "syspulse.requireTouchIDForAdmin"
    }

    // MARK: - Appearance & Theme
    @Published var themeID: AppThemeID {
        didSet { defaults.set(themeID.rawValue, forKey: Keys.themeID) }
    }

    @Published var useCustomAccent: Bool {
        didSet { defaults.set(useCustomAccent, forKey: Keys.useCustomAccent) }
    }

    @Published var customAccentHex: String {
        didSet { defaults.set(customAccentHex, forKey: Keys.customAccentHex) }
    }

    @Published var glassOpacity: Double {
        didSet { defaults.set(glassOpacity, forKey: Keys.glassOpacity) }
    }

    // MARK: - General Settings
    @Published var refreshInterval: Double {
        didSet { defaults.set(refreshInterval, forKey: Keys.refreshInterval) }
    }

    @Published var temperatureUnit: TemperatureUnit {
        didSet { defaults.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit) }
    }

    @Published var memoryMenuFormat: MemoryMenuFormat {
        didSet { defaults.set(memoryMenuFormat.rawValue, forKey: Keys.memoryMenuFormat) }
    }

    @Published var showDockIcon: Bool {
        didSet {
            defaults.set(showDockIcon, forKey: Keys.showDockIcon)
            applyDockIconPolicy()
        }
    }

    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String? = nil

    // MARK: - Menu Bar Items
    @Published var menuBarItems: [MenuBarItemConfig] {
        didSet {
            if let data = try? JSONEncoder().encode(menuBarItems) {
                defaults.set(data, forKey: Keys.menuBarItems)
            }
        }
    }

    @Published var menuBarColorMode: MenuBarColorMode {
        didSet { defaults.set(menuBarColorMode.rawValue, forKey: Keys.menuBarColorMode) }
    }

    @Published var menuBarSpacing: MenuBarSpacing {
        didSet { defaults.set(menuBarSpacing.rawValue, forKey: Keys.menuBarSpacing) }
    }

    @Published var menuBarShowDividers: Bool {
        didSet { defaults.set(menuBarShowDividers, forKey: Keys.menuBarShowDividers) }
    }

    @Published var menuBarNetworkFormat: MenuBarNetworkFormat {
        didSet { defaults.set(menuBarNetworkFormat.rawValue, forKey: Keys.menuBarNetworkFormat) }
    }

    // MARK: - Dashboard Layout
    @Published var visibleCards: Set<DashboardCardKind> {
        didSet {
            let raw = visibleCards.map(\.rawValue)
            defaults.set(raw, forKey: Keys.visibleCards)
        }
    }

    @Published var hideReadOnlyDiskImages: Bool {
        didSet { defaults.set(hideReadOnlyDiskImages, forKey: Keys.hideReadOnlyDiskImages) }
    }

    // MARK: - Alerts
    @Published var alertsEnabled: Bool {
        didSet { defaults.set(alertsEnabled, forKey: Keys.alertsEnabled) }
    }

    @Published var cpuAlertThreshold: Double {
        didSet { defaults.set(cpuAlertThreshold, forKey: Keys.cpuAlertThreshold) }
    }

    @Published var ramAlertThreshold: Double {
        didSet { defaults.set(ramAlertThreshold, forKey: Keys.ramAlertThreshold) }
    }

    @Published var tempAlertThreshold: Double {
        didSet { defaults.set(tempAlertThreshold, forKey: Keys.tempAlertThreshold) }
    }

    // MARK: - Process Preferences
    @Published var processSortKey: ProcessSortKey {
        didSet { defaults.set(processSortKey.rawValue, forKey: Keys.processSortKey) }
    }

    @Published var processSortDescending: Bool {
        didSet { defaults.set(processSortDescending, forKey: Keys.processSortDescending) }
    }

    // MARK: - Maintenance & Security
    @Published var dashboardMode: DashboardWorkspaceMode = .monitor
    @Published var selectedMaintenanceTool: MaintenanceToolTab = .deepClean

    @Published var requireTouchIDForAdmin: Bool {
        didSet { defaults.set(requireTouchIDForAdmin, forKey: Keys.requireTouchIDForAdmin) }
    }

    private init() {
        let savedTheme = defaults.string(forKey: Keys.themeID).flatMap(AppThemeID.init(rawValue:)) ?? .obsidianDark
        self.themeID = savedTheme
        self.useCustomAccent = defaults.bool(forKey: Keys.useCustomAccent)
        self.customAccentHex = defaults.string(forKey: Keys.customAccentHex) ?? "#38BDF8"
        self.glassOpacity = defaults.object(forKey: Keys.glassOpacity) as? Double ?? 0.72

        let savedInterval = defaults.object(forKey: Keys.refreshInterval) as? Double ?? 1.0
        self.refreshInterval = [0.5, 1.0, 2.0, 5.0].contains(savedInterval) ? savedInterval : 1.0

        self.temperatureUnit = defaults.string(forKey: Keys.temperatureUnit).flatMap(TemperatureUnit.init(rawValue:)) ?? .celsius
        self.memoryMenuFormat = defaults.string(forKey: Keys.memoryMenuFormat).flatMap(MemoryMenuFormat.init(rawValue:)) ?? .usedGB
        self.showDockIcon = defaults.bool(forKey: Keys.showDockIcon)

        if let data = defaults.data(forKey: Keys.menuBarItems),
           let decoded = try? JSONDecoder().decode([MenuBarItemConfig].self, from: data),
           !decoded.isEmpty {
            // Ensure any new enum cases are preserved
            var items = decoded
            for kind in MenuBarMetricKind.allCases where !items.contains(where: { $0.kind == kind }) {
                items.append(MenuBarItemConfig(kind: kind, isEnabled: false, style: .stackedLabel))
            }
            self.menuBarItems = items
        } else {
            self.menuBarItems = MenuBarItemConfig.defaults
        }

        self.menuBarColorMode = defaults.string(forKey: Keys.menuBarColorMode).flatMap(MenuBarColorMode.init(rawValue:)) ?? .themeAccents
        self.menuBarSpacing = defaults.string(forKey: Keys.menuBarSpacing).flatMap(MenuBarSpacing.init(rawValue:)) ?? .normal
        if defaults.object(forKey: Keys.menuBarShowDividers) != nil {
            self.menuBarShowDividers = defaults.bool(forKey: Keys.menuBarShowDividers)
        } else {
            self.menuBarShowDividers = false
        }
        self.menuBarNetworkFormat = defaults.string(forKey: Keys.menuBarNetworkFormat).flatMap(MenuBarNetworkFormat.init(rawValue:)) ?? .fullUnit

        if let rawCards = defaults.stringArray(forKey: Keys.visibleCards) {
            let parsed = Set(rawCards.compactMap(DashboardCardKind.init(rawValue:)))
            self.visibleCards = parsed.isEmpty ? Set(DashboardCardKind.allCases) : parsed
        } else {
            self.visibleCards = Set(DashboardCardKind.allCases)
        }

        if defaults.object(forKey: Keys.hideReadOnlyDiskImages) != nil {
            self.hideReadOnlyDiskImages = defaults.bool(forKey: Keys.hideReadOnlyDiskImages)
        } else {
            self.hideReadOnlyDiskImages = true
        }

        if defaults.object(forKey: Keys.alertsEnabled) != nil {
            self.alertsEnabled = defaults.bool(forKey: Keys.alertsEnabled)
        } else {
            self.alertsEnabled = true
        }

        self.cpuAlertThreshold = defaults.object(forKey: Keys.cpuAlertThreshold) as? Double ?? 85.0
        self.ramAlertThreshold = defaults.object(forKey: Keys.ramAlertThreshold) as? Double ?? 85.0
        self.tempAlertThreshold = defaults.object(forKey: Keys.tempAlertThreshold) as? Double ?? 90.0

        self.processSortKey = defaults.string(forKey: Keys.processSortKey).flatMap(ProcessSortKey.init(rawValue:)) ?? .cpu
        if defaults.object(forKey: Keys.processSortDescending) != nil {
            self.processSortDescending = defaults.bool(forKey: Keys.processSortDescending)
        } else {
            self.processSortDescending = true
        }

        if defaults.object(forKey: Keys.requireTouchIDForAdmin) != nil {
            self.requireTouchIDForAdmin = defaults.bool(forKey: Keys.requireTouchIDForAdmin)
        } else {
            self.requireTouchIDForAdmin = true
        }

        refreshLaunchAtLoginStatus()
    }

    // MARK: - Palettes

    static func basePalette(for id: AppThemeID) -> PulseThemePalette {
        switch id {
        case .obsidianDark:
            return PulseThemePalette(
                id: .obsidianDark,
                displayName: "Obsidian Dark",
                description: "Pitch-charcoal btop contrast with crisp cyan & emerald telemetry",
                windowTint: Color(hex: "#0A0D14"),
                cardBackground: Color(hex: "#121722"),
                cardBorder: Color.white.opacity(0.09),
                primaryAccent: Color(hex: "#38BDF8"),
                secondaryAccent: Color(hex: "#818CF8"),
                cpuColor: Color(hex: "#38BDF8"),
                eCoreColor: Color(hex: "#34D399"),
                gpuColor: Color(hex: "#A78BFA"),
                ramColor: Color(hex: "#2DD4BF"),
                swapColor: Color(hex: "#FBBF24"),
                diskReadColor: Color(hex: "#34D399"),
                diskWriteColor: Color(hex: "#FB923C"),
                netDownColor: Color(hex: "#38BDF8"),
                netUpColor: Color(hex: "#F472B6"),
                alertColor: Color(hex: "#EF4444"),
                warningColor: Color(hex: "#F59E0B"),
                okColor: Color(hex: "#10B981")
            )
        case .crimsonPulse:
            return PulseThemePalette(
                id: .crimsonPulse,
                displayName: "Crimson Pulse",
                description: "Deep volcanic slate with vibrant rose-crimson & amber energy",
                windowTint: Color(hex: "#12090D"),
                cardBackground: Color(hex: "#1C1016"),
                cardBorder: Color(hex: "#FB7185").opacity(0.16),
                primaryAccent: Color(hex: "#F43F5E"),
                secondaryAccent: Color(hex: "#FB923C"),
                cpuColor: Color(hex: "#F43F5E"),
                eCoreColor: Color(hex: "#FB923C"),
                gpuColor: Color(hex: "#E879F9"),
                ramColor: Color(hex: "#FB7185"),
                swapColor: Color(hex: "#FBBF24"),
                diskReadColor: Color(hex: "#FB923C"),
                diskWriteColor: Color(hex: "#F43F5E"),
                netDownColor: Color(hex: "#38BDF8"),
                netUpColor: Color(hex: "#F43F5E"),
                alertColor: Color(hex: "#FF2E4C"),
                warningColor: Color(hex: "#F59E0B"),
                okColor: Color(hex: "#34D399")
            )
        case .cyberNeon:
            return PulseThemePalette(
                id: .cyberNeon,
                displayName: "Cyber Neon",
                description: "Midnight ultraviolet with laser cyan & synthwave magenta",
                windowTint: Color(hex: "#090814"),
                cardBackground: Color(hex: "#121024"),
                cardBorder: Color(hex: "#22D3EE").opacity(0.18),
                primaryAccent: Color(hex: "#22D3EE"),
                secondaryAccent: Color(hex: "#E879F9"),
                cpuColor: Color(hex: "#22D3EE"),
                eCoreColor: Color(hex: "#4ADE80"),
                gpuColor: Color(hex: "#E879F9"),
                ramColor: Color(hex: "#A855F7"),
                swapColor: Color(hex: "#FACC15"),
                diskReadColor: Color(hex: "#4ADE80"),
                diskWriteColor: Color(hex: "#F472B6"),
                netDownColor: Color(hex: "#22D3EE"),
                netUpColor: Color(hex: "#E879F9"),
                alertColor: Color(hex: "#FF3366"),
                warningColor: Color(hex: "#FACC15"),
                okColor: Color(hex: "#4ADE80")
            )
        case .macOSNative:
            return PulseThemePalette(
                id: .macOSNative,
                displayName: "macOS Native",
                description: "Clean Sonoma/Sequoia graphite glass with native Apple system colors",
                windowTint: Color(hex: "#151619"),
                cardBackground: Color(hex: "#1E2025"),
                cardBorder: Color.white.opacity(0.11),
                primaryAccent: Color(nsColor: .systemBlue),
                secondaryAccent: Color(nsColor: .systemIndigo),
                cpuColor: Color(nsColor: .systemBlue),
                eCoreColor: Color(nsColor: .systemGreen),
                gpuColor: Color(nsColor: .systemPurple),
                ramColor: Color(nsColor: .systemTeal),
                swapColor: Color(nsColor: .systemOrange),
                diskReadColor: Color(nsColor: .systemGreen),
                diskWriteColor: Color(nsColor: .systemOrange),
                netDownColor: Color(nsColor: .systemBlue),
                netUpColor: Color(nsColor: .systemPink),
                alertColor: Color(nsColor: .systemRed),
                warningColor: Color(nsColor: .systemYellow),
                okColor: Color(nsColor: .systemGreen)
            )
        }
    }

    var palette: PulseThemePalette {
        let base = Self.basePalette(for: themeID)
        guard useCustomAccent else { return base }
        let custom = Color(hex: customAccentHex)
        return PulseThemePalette(
            id: base.id,
            displayName: base.displayName,
            description: base.description,
            windowTint: base.windowTint,
            cardBackground: base.cardBackground,
            cardBorder: custom.opacity(0.22),
            primaryAccent: custom,
            secondaryAccent: base.secondaryAccent,
            cpuColor: custom,
            eCoreColor: base.eCoreColor,
            gpuColor: base.gpuColor,
            ramColor: base.ramColor,
            swapColor: base.swapColor,
            diskReadColor: base.diskReadColor,
            diskWriteColor: base.diskWriteColor,
            netDownColor: custom,
            netUpColor: base.netUpColor,
            alertColor: base.alertColor,
            warningColor: base.warningColor,
            okColor: base.okColor
        )
    }

    var customAccentColor: Color {
        get { Color(hex: customAccentHex) }
        set { customAccentHex = newValue.toHex() }
    }

    // MARK: - Actions

    func isCardVisible(_ card: DashboardCardKind) -> Bool {
        visibleCards.contains(card)
    }

    func toggleCard(_ card: DashboardCardKind) {
        if visibleCards.contains(card) {
            // Keep at least one card visible so dashboard is never empty
            if visibleCards.count > 1 {
                visibleCards.remove(card)
            }
        } else {
            visibleCards.insert(card)
        }
    }

    func moveMenuBarItem(fromOffsets source: IndexSet, toOffset destination: Int) {
        menuBarItems.move(fromOffsets: source, toOffset: destination)
    }

    func moveMenuBarItem(kind: MenuBarMetricKind, direction: Int) {
        guard let idx = menuBarItems.firstIndex(where: { $0.kind == kind }) else { return }
        let target = idx + direction
        guard target >= 0 && target < menuBarItems.count else { return }
        menuBarItems.swapAt(idx, target)
    }

    func applyStyleToAllEnabled(_ style: MenuBarDisplayStyle) {
        menuBarItems = menuBarItems.map { item in
            var copy = item
            if copy.isEnabled {
                copy.style = style
            }
            return copy
        }
    }

    func applyMenuBarPreset(_ preset: MenuBarLayoutPreset) {
        switch preset {
        case .statsStacked:
            menuBarItems = [
                MenuBarItemConfig(kind: .cpu, isEnabled: true, style: .stackedLabel),
                MenuBarItemConfig(kind: .memory, isEnabled: true, style: .stackedLabel),
                MenuBarItemConfig(kind: .network, isEnabled: true, style: .stackedLabel),
                MenuBarItemConfig(kind: .gpu, isEnabled: false, style: .stackedLabel),
                MenuBarItemConfig(kind: .diskIO, isEnabled: false, style: .stackedLabel),
                MenuBarItemConfig(kind: .temperature, isEnabled: false, style: .stackedLabel),
                MenuBarItemConfig(kind: .diskSpace, isEnabled: false, style: .stackedLabel)
            ]
            memoryMenuFormat = .percentage
            menuBarColorMode = .monochrome
            menuBarShowDividers = false
            menuBarSpacing = .normal
            menuBarNetworkFormat = .fullUnit

        case .btopTelemetry:
            menuBarItems = [
                MenuBarItemConfig(kind: .cpu, isEnabled: true, style: .miniGraph),
                MenuBarItemConfig(kind: .gpu, isEnabled: true, style: .barGauge),
                MenuBarItemConfig(kind: .memory, isEnabled: true, style: .ringGauge),
                MenuBarItemConfig(kind: .network, isEnabled: true, style: .stackedLabel),
                MenuBarItemConfig(kind: .temperature, isEnabled: true, style: .pillBadge),
                MenuBarItemConfig(kind: .diskIO, isEnabled: false, style: .stackedLabel),
                MenuBarItemConfig(kind: .diskSpace, isEnabled: false, style: .ringGauge)
            ]
            memoryMenuFormat = .usedGB
            menuBarColorMode = .themeAccents
            menuBarShowDividers = true
            menuBarSpacing = .normal
            menuBarNetworkFormat = .arrowsCompact

        case .minimalRings:
            menuBarItems = [
                MenuBarItemConfig(kind: .cpu, isEnabled: true, style: .ringGauge),
                MenuBarItemConfig(kind: .gpu, isEnabled: true, style: .ringGauge),
                MenuBarItemConfig(kind: .memory, isEnabled: true, style: .ringGauge),
                MenuBarItemConfig(kind: .network, isEnabled: true, style: .compactText),
                MenuBarItemConfig(kind: .temperature, isEnabled: false, style: .ringGauge),
                MenuBarItemConfig(kind: .diskIO, isEnabled: false, style: .compactText),
                MenuBarItemConfig(kind: .diskSpace, isEnabled: false, style: .ringGauge)
            ]
            memoryMenuFormat = .percentage
            menuBarColorMode = .trafficLight
            menuBarShowDividers = false
            menuBarSpacing = .normal
            menuBarNetworkFormat = .arrowsCompact

        case .equalizerPro:
            menuBarItems = [
                MenuBarItemConfig(kind: .cpu, isEnabled: true, style: .barGauge),
                MenuBarItemConfig(kind: .gpu, isEnabled: true, style: .barGauge),
                MenuBarItemConfig(kind: .memory, isEnabled: true, style: .stackedGraph),
                MenuBarItemConfig(kind: .diskIO, isEnabled: true, style: .stackedLabel),
                MenuBarItemConfig(kind: .network, isEnabled: true, style: .stackedLabel),
                MenuBarItemConfig(kind: .temperature, isEnabled: true, style: .iconAndText),
                MenuBarItemConfig(kind: .diskSpace, isEnabled: false, style: .barGauge)
            ]
            memoryMenuFormat = .usedTotal
            menuBarColorMode = .themeAccents
            menuBarShowDividers = true
            menuBarSpacing = .tight
            menuBarNetworkFormat = .arrowsFull

        case .pillDeck:
            menuBarItems = [
                MenuBarItemConfig(kind: .cpu, isEnabled: true, style: .pillBadge),
                MenuBarItemConfig(kind: .gpu, isEnabled: true, style: .pillBadge),
                MenuBarItemConfig(kind: .memory, isEnabled: true, style: .pillBadge),
                MenuBarItemConfig(kind: .network, isEnabled: true, style: .pillBadge),
                MenuBarItemConfig(kind: .temperature, isEnabled: true, style: .pillBadge),
                MenuBarItemConfig(kind: .diskIO, isEnabled: false, style: .pillBadge),
                MenuBarItemConfig(kind: .diskSpace, isEnabled: false, style: .pillBadge)
            ]
            memoryMenuFormat = .usedGB
            menuBarColorMode = .themeAccents
            menuBarShowDividers = false
            menuBarSpacing = .tight
            menuBarNetworkFormat = .arrowsCompact
        }
    }

    func applyDockIconPolicy() {
        let policy: NSApplication.ActivationPolicy = showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if showDockIcon {
                NSApp.activate(ignoringOtherApps: false)
            }
        }
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            refreshLaunchAtLoginStatus()
        } catch {
            refreshLaunchAtLoginStatus()
            launchAtLoginError = "Launch at Login requires running SYSPULSE.app from /Applications (\(error.localizedDescription))."
        }
    }

    func resetToDefaults() {
        themeID = .obsidianDark
        useCustomAccent = false
        customAccentHex = "#38BDF8"
        glassOpacity = 0.72
        refreshInterval = 1.0
        temperatureUnit = .celsius
        memoryMenuFormat = .usedGB
        showDockIcon = false
        menuBarItems = MenuBarItemConfig.defaults
        menuBarColorMode = .themeAccents
        menuBarSpacing = .normal
        menuBarShowDividers = false
        menuBarNetworkFormat = .fullUnit
        visibleCards = Set(DashboardCardKind.allCases)
        hideReadOnlyDiskImages = true
        alertsEnabled = true
        cpuAlertThreshold = 85.0
        ramAlertThreshold = 85.0
        tempAlertThreshold = 90.0
        processSortKey = .cpu
        processSortDescending = true
        requireTouchIDForAdmin = true
    }
}
