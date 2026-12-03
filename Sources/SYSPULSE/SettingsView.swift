import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case menuBar = "Menu Bar"
    case appearance = "Appearance"
    case layout = "Dashboard"
    case alerts = "Alerts"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .appearance: return "paintpalette"
        case .layout: return "square.grid.2x2"
        case .alerts: return "bell.badge"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var theme: ThemeManager
    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsTab(theme: theme)
                .tabItem { Label(SettingsTab.general.rawValue, systemImage: SettingsTab.general.symbol) }
                .tag(SettingsTab.general)

            MenuBarSettingsTab(monitor: monitor, theme: theme)
                .tabItem { Label(SettingsTab.menuBar.rawValue, systemImage: SettingsTab.menuBar.symbol) }
                .tag(SettingsTab.menuBar)

            AppearanceSettingsTab(theme: theme)
                .tabItem { Label(SettingsTab.appearance.rawValue, systemImage: SettingsTab.appearance.symbol) }
                .tag(SettingsTab.appearance)

            LayoutSettingsTab(theme: theme)
                .tabItem { Label(SettingsTab.layout.rawValue, systemImage: SettingsTab.layout.symbol) }
                .tag(SettingsTab.layout)

            AlertsSettingsTab(theme: theme)
                .tabItem { Label(SettingsTab.alerts.rawValue, systemImage: SettingsTab.alerts.symbol) }
                .tag(SettingsTab.alerts)
        }
        .padding(16)
        .frame(width: 660, height: 580)
        .preferredColorScheme(.dark)
    }
}

// MARK: - 1. General Tab

private struct GeneralSettingsTab: View {
    @ObservedObject var theme: ThemeManager
    private let intervals: [Double] = [0.5, 1.0, 2.0, 5.0]

    var body: some View {
        Form {
            Section("Startup & App Behavior") {
                Toggle("Launch SYSPULSE at Login", isOn: Binding(
                    get: { theme.launchAtLogin },
                    set: { theme.setLaunchAtLogin($0) }
                ))
                if let err = theme.launchAtLoginError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Toggle("Show Dock Icon", isOn: $theme.showDockIcon)
                Text("When disabled, SYSPULSE runs purely in the Menu Bar with zero Dock clutter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Security & Privileges") {
                Toggle("Touch ID for Admin Actions", isOn: $theme.requireTouchIDForAdmin)
                Text("Prompts Touch ID (or your Mac password) before flushing DNS, purging RAM, permanently deleting files, or removing protected apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Telemetry & Units") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Sampling Refresh Rate")
                        Spacer()
                        Text(String(format: "%.1fs", theme.refreshInterval))
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(theme.palette.primaryAccent)
                    }

                    Picker("", selection: $theme.refreshInterval) {
                        ForEach(intervals, id: \.self) { val in
                            Text(val == 0.5 ? "0.5s (Ultra)" : "\(Int(val))s").tag(val)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Picker("Temperature Unit", selection: $theme.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Menu Bar RAM Format", selection: $theme.memoryMenuFormat) {
                    ForEach(MemoryMenuFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Creator") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Built by Rabby (\(CreatorInfo.handle))")
                            .font(.system(size: 12, weight: .semibold))
                        Text("AI & Video Editor · macOS Tools & Creative Workflows")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(CreatorInfo.instagramURL)
                    } label: {
                        Label("Instagram", systemImage: "camera.aperture")
                    }
                    Button {
                        NSWorkspace.shared.open(CreatorInfo.githubURL)
                    } label: {
                        Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Reset All Settings to Defaults", role: .destructive) {
                        theme.resetToDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 2. Menu Bar Tab

private struct MenuBarSettingsTab: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var theme: ThemeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Live Preview
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("LIVE MENU BAR PREVIEW")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu("Apply Style to All…") {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            Button(style.rawValue) {
                                theme.applyStyleToAllEnabled(style)
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.system(size: 11, weight: .medium))
                }

                HStack {
                    Spacer()
                    MenuBarPreviewStrip(monitor: monitor, theme: theme)
                    Spacer()
                }
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.38), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Quick Layout Presets
            VStack(alignment: .leading, spacing: 5) {
                Text("QUICK PRESETS")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MenuBarLayoutPreset.allCases) { preset in
                            Button {
                                theme.applyMenuBarPreset(preset)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.rawValue)
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(.primary)
                                    Text(preset.subtitle)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(width: 155, alignment: .leading)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(theme.palette.primaryAccent.opacity(0.28), lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                        }
                    }
                }
            }

            // Global Styling Options
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Colors:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $theme.menuBarColorMode) {
                            ForEach(MenuBarColorMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }

                    HStack(spacing: 6) {
                        Text("Net:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $theme.menuBarNetworkFormat) {
                            ForEach(MenuBarNetworkFormat.allCases) { fmt in
                                Text(fmt.rawValue).tag(fmt)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 105)
                    }

                    Spacer()

                    Toggle("Dividers", isOn: $theme.menuBarShowDividers)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Spacing:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $theme.menuBarSpacing) {
                            ForEach(MenuBarSpacing.allCases) { sp in
                                Text(sp.rawValue).tag(sp)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    HStack(spacing: 6) {
                        Text("RAM:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $theme.memoryMenuFormat) {
                            ForEach(MemoryMenuFormat.allCases) { fmt in
                                Text(fmt.rawValue).tag(fmt)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 125)
                    }

                    Spacer()
                }
            }
            .padding(9)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text("Drag rows to reorder or toggle metrics ON/OFF and mix & match widget styles:")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                ForEach($theme.menuBarItems) { $item in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)

                        Image(systemName: item.kind.sfSymbol)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.palette.primaryAccent)
                            .frame(width: 18)

                        Toggle(item.kind.title, isOn: $item.isEnabled)
                            .toggleStyle(.switch)

                        Spacer()

                        Picker("", selection: $item.style) {
                            ForEach(MenuBarDisplayStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                        .disabled(!item.isEnabled)

                        HStack(spacing: 2) {
                            Button {
                                theme.moveMenuBarItem(kind: item.kind, direction: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.borderless)
                            .disabled(theme.menuBarItems.first?.kind == item.kind)

                            Button {
                                theme.moveMenuBarItem(kind: item.kind, direction: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.borderless)
                            .disabled(theme.menuBarItems.last?.kind == item.kind)
                        }
                    }
                    .padding(.vertical, 2.5)
                }
                .onMove { source, destination in
                    theme.moveMenuBarItem(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// MARK: - 3. Appearance & Themes Tab

private struct AppearanceSettingsTab: View {
    @ObservedObject var theme: ThemeManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("BUILT-IN THEMES")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(AppThemeID.allCases) { id in
                        let pal = ThemeManager.basePalette(for: id)
                        let selected = theme.themeID == id
                        Button {
                            theme.themeID = id
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(pal.displayName)
                                        .font(.system(size: 12.5, weight: .bold))
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(pal.primaryAccent)
                                    }
                                }
                                Text(pal.description)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                HStack(spacing: 6) {
                                    Circle().fill(pal.primaryAccent).frame(width: 12, height: 12)
                                    Circle().fill(pal.secondaryAccent).frame(width: 12, height: 12)
                                    Circle().fill(pal.eCoreColor).frame(width: 12, height: 12)
                                    Circle().fill(pal.netUpColor).frame(width: 12, height: 12)
                                    Spacer()
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(pal.cardBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(selected ? pal.primaryAccent : Color.white.opacity(0.1), lineWidth: selected ? 2 : 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(CrispPlainButtonStyle())
                    }
                }

                Divider()

                Form {
                    Section("Custom Accent & Glass") {
                        Toggle("Override Theme Accent Color", isOn: $theme.useCustomAccent)
                        if theme.useCustomAccent {
                            ColorPicker("Custom Accent Color", selection: Binding(
                                get: { theme.customAccentColor },
                                set: { theme.customAccentColor = $0 }
                            ), supportsOpacity: false)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Glass Tint Opacity")
                                Spacer()
                                Text("\(Int(round(theme.glassOpacity * 100)))%")
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundStyle(theme.palette.primaryAccent)
                            }
                            Slider(value: $theme.glassOpacity, in: 0.25...0.95, step: 0.05)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(height: 170)
            }
        }
    }
}

// MARK: - 4. Dashboard Layout Tab

private struct LayoutSettingsTab: View {
    @ObservedObject var theme: ThemeManager

    var body: some View {
        Form {
            Section("Modular Dashboard Cards") {
                ForEach(DashboardCardKind.allCases) { card in
                    HStack(spacing: 10) {
                        Image(systemName: card.sfSymbol)
                            .font(.system(size: 14))
                            .foregroundStyle(theme.palette.primaryAccent)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.title)
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(card.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { theme.isCardVisible(card) },
                            set: { _ in theme.toggleCard(card) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(theme.visibleCards.count == 1 && theme.isCardVisible(card))
                    }
                    .padding(.vertical, 3)
                }
            }

            Section("Storage Filtering") {
                Toggle("Hide Read-Only Disk Images (.dmg)", isOn: $theme.hideReadOnlyDiskImages)
                Text("Keeps mounted installer disk images out of your Storage card while showing internal and external SSDs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 5. Alerts Tab

private struct AlertsSettingsTab: View {
    @ObservedObject var theme: ThemeManager

    var body: some View {
        Form {
            Section("Threshold Visual Alerts") {
                Toggle("Highlight Exceeded Metrics in Red in Menu Bar & Dashboard", isOn: $theme.alertsEnabled)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("CPU Usage Alert Threshold")
                        Spacer()
                        Text("\(Int(theme.cpuAlertThreshold))%")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(theme.palette.alertColor)
                    }
                    Slider(value: $theme.cpuAlertThreshold, in: 50...99, step: 1)
                        .disabled(!theme.alertsEnabled)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Memory Usage Alert Threshold")
                        Spacer()
                        Text("\(Int(theme.ramAlertThreshold))%")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(theme.palette.alertColor)
                    }
                    Slider(value: $theme.ramAlertThreshold, in: 50...99, step: 1)
                        .disabled(!theme.alertsEnabled)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("SoC Temperature Alert Threshold")
                        Spacer()
                        Text(theme.temperatureUnit.format(theme.tempAlertThreshold))
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(theme.palette.alertColor)
                    }
                    Slider(value: $theme.tempAlertThreshold, in: 60...105, step: 1)
                        .disabled(!theme.alertsEnabled)
                }
            }

            Section("Preview") {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "cpu")
                            .foregroundStyle(theme.palette.alertColor)
                        Text("\(Int(theme.cpuAlertThreshold + 4))%")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(theme.palette.alertColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))

                    Text("Example Menu Bar warning state when usage exceeds \(Int(theme.cpuAlertThreshold))%.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
