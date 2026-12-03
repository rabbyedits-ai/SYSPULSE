import AppKit
import Charts
import SwiftUI

// MARK: - Native Frosted Glass Background

struct VisualEffectGlass: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - Main Dashboard View

struct DashboardView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var theme: ThemeManager

    let isFloatingWindow: Bool
    let onTogglePopOut: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @State private var searchText: String = ""
    @State private var pendingAction: PendingProcessAction? = nil
    @State private var signalFeedback: String? = nil

    private struct PendingProcessAction: Identifiable {
        let id = UUID()
        let process: ProcessMetric
        let isForceKill: Bool
    }

    var body: some View {
        let palette = theme.palette
        let snap = monitor.snapshot

        ZStack {
            ZStack {
                if !isFloatingWindow {
                    VisualEffectGlass(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                }
                palette.windowTint.opacity(theme.glassOpacity)
            }
            .ignoresSafeArea(.all)

            VStack(spacing: 10) {
                headerBar(snap: snap, palette: palette)
                modeSwitcher(palette: palette)

                if theme.dashboardMode == .maintenance {
                    MaintenanceView(theme: theme)
                } else {
                    if let feedback = signalFeedback {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(palette.warningColor)
                            Text(feedback)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer()
                            Button("Dismiss") {
                                signalFeedback = nil
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.primaryAccent)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.warningColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.warningColor.opacity(0.3), lineWidth: 1))
                    }

                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 10) {
                            if theme.isCardVisible(.cpuGpu) {
                                CPUGPUCard(snap: snap, history: monitor.history, theme: theme, palette: palette)
                            }

                            if theme.isCardVisible(.memory) && theme.isCardVisible(.disks) {
                                HStack(alignment: .top, spacing: 10) {
                                    MemoryCard(snap: snap, theme: theme, palette: palette)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    DisksCard(snap: snap, history: monitor.history, palette: palette)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                }
                            } else if theme.isCardVisible(.memory) {
                                MemoryCard(snap: snap, theme: theme, palette: palette)
                            } else if theme.isCardVisible(.disks) {
                                DisksCard(snap: snap, history: monitor.history, palette: palette)
                            }

                            if theme.isCardVisible(.network) {
                                NetworkCard(snap: snap, history: monitor.history, palette: palette)
                            }

                            if theme.isCardVisible(.processes) {
                                ProcessManagerCard(
                                    processes: filteredProcesses(from: snap.processes),
                                    totalProcessCount: snap.totalProcessCount,
                                    searchText: $searchText,
                                    sortKey: $theme.processSortKey,
                                    sortDescending: $theme.processSortDescending,
                                    palette: palette,
                                    onTerminate: { proc in
                                        pendingAction = PendingProcessAction(process: proc, isForceKill: false)
                                    },
                                    onForceKill: { proc in
                                        pendingAction = PendingProcessAction(process: proc, isForceKill: true)
                                    }
                                )
                            }
                        }
                        .padding(.bottom, 4)
                    }
                }

                CreatorFooterBar(palette: palette)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .padding(.top, isFloatingWindow ? 6 : 12)
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 680, idealWidth: 710, minHeight: 440)
        .alert(item: $pendingAction) { action in
            let verb = action.isForceKill ? "Force Kill (SIGKILL)" : "Terminate (SIGTERM)"
            return Alert(
                title: Text("\(verb) \(action.process.name)?"),
                message: Text(
                    action.isForceKill
                        ? "PID \(action.process.id) will be terminated immediately without saving unsaved state."
                        : "PID \(action.process.id) will be asked to quit gracefully."
                ),
                primaryButton: .destructive(Text(action.isForceKill ? "Force Kill" : "Terminate")) {
                    let sig = action.isForceKill ? SIGKILL : SIGTERM
                    let res = monitor.sendSignal(sig, to: action.process.id)
                    if case .failure(let err) = res {
                        signalFeedback = err.localizedDescription
                    }
                },
                secondaryButton: .cancel()
            )
        }
    }

    // MARK: - Mode Switcher & Header Bar

    private func modeSwitcher(palette: PulseThemePalette) -> some View {
        HStack(spacing: 6) {
            ForEach(DashboardWorkspaceMode.allCases) { mode in
                let selected = theme.dashboardMode == mode
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        theme.dashboardMode = mode
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 11.5, weight: .bold))
                        Text(mode.rawValue)
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        selected
                            ? LinearGradient(
                                colors: [palette.primaryAccent.opacity(0.28), palette.secondaryAccent.opacity(0.2)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            : LinearGradient(colors: [Color.clear, Color.clear], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? palette.primaryAccent.opacity(0.65) : Color.clear, lineWidth: 1)
                    )
                    .foregroundStyle(selected ? .primary : .secondary)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(CrispPlainButtonStyle())
            }
        }
        .padding(4)
        .background(palette.cardBackground.opacity(0.62), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: 1)
        )
    }

    private func headerBar(snap: TelemetrySnapshot, palette: PulseThemePalette) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.primaryAccent.opacity(0.28), palette.secondaryAccent.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 26, height: 26)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(palette.primaryAccent.opacity(0.45), lineWidth: 1)
                        )
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.primaryAccent)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("SYSPULSE")
                            .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                            .tracking(1.0)
                        if monitor.isPaused {
                            Text("PAUSED")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(palette.warningColor.opacity(0.22), in: Capsule())
                                .foregroundStyle(palette.warningColor)
                        }
                    }
                    Text("\(snap.cpu.chipName) · \(snap.cpu.pCoreCount)P+\(snap.cpu.eCoreCount)E CPU · \(snap.gpu.coreCount)C GPU")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            // Uptime & Thermal Pills
            HStack(spacing: 6) {
                HeaderPill(
                    icon: "clock",
                    text: "up \(PulseFormat.uptime(snap.cpu.uptimeSeconds))",
                    tint: .secondary
                )

                let tempLabel: String = {
                    if let c = snap.thermal.socTempCelsius {
                        return "\(theme.temperatureUnit.format(c)) · \(snap.thermal.thermalStateLabel)"
                    }
                    return "Thermal: \(snap.thermal.thermalStateLabel)"
                }()
                let isHot = (snap.thermal.socTempCelsius ?? 0) >= theme.tempAlertThreshold
                    || snap.thermal.thermalState == .serious
                    || snap.thermal.thermalState == .critical
                HeaderPill(
                    icon: "thermometer.medium",
                    text: tempLabel,
                    tint: isHot ? palette.alertColor : palette.okColor
                )
            }

            // Action Buttons
            HStack(spacing: 4) {
                HeaderIconButton(
                    systemName: monitor.isPaused ? "play.fill" : "pause.fill",
                    helpText: monitor.isPaused ? "Resume Telemetry" : "Pause Telemetry",
                    tint: monitor.isPaused ? palette.warningColor : .secondary,
                    action: { monitor.togglePause() }
                )

                HeaderIconButton(
                    systemName: isFloatingWindow ? "menubar.arrow.up.rectangle" : "macwindow.on.rectangle",
                    helpText: isFloatingWindow ? "Dock Back to Menu Bar" : "Pop Out Floating Always-on-Top Window",
                    tint: isFloatingWindow ? palette.primaryAccent : .secondary,
                    action: onTogglePopOut
                )

                HeaderIconButton(
                    systemName: "gearshape.fill",
                    helpText: "Settings (⌘,)",
                    tint: .secondary,
                    action: onOpenSettings
                )

                HeaderIconButton(
                    systemName: "power",
                    helpText: "Quit SYSPULSE",
                    tint: .secondary,
                    action: onQuit
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.cardBackground.opacity(0.62), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: 1)
        )
    }

    private func filteredProcesses(from list: [ProcessMetric]) -> [ProcessMetric] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [ProcessMetric]
        if query.isEmpty {
            filtered = list
        } else {
            filtered = list.filter { proc in
                proc.name.lowercased().contains(query)
                || proc.commandPath.lowercased().contains(query)
                || proc.user.lowercased().contains(query)
                || String(proc.id).contains(query)
            }
        }

        let sorted = filtered.sorted { lhs, rhs in
            let result: Bool
            switch theme.processSortKey {
            case .cpu:
                if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.05 {
                    result = lhs.cpuPercent < rhs.cpuPercent
                } else {
                    result = lhs.memoryBytes < rhs.memoryBytes
                }
            case .memory:
                result = lhs.memoryBytes < rhs.memoryBytes
            case .name:
                result = lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .pid:
                result = lhs.id < rhs.id
            }
            return theme.processSortDescending ? !result : result
        }

        return Array(sorted.prefix(75))
    }
}

// MARK: - Reusable Card Chrome

private struct DashboardCard<Content: View>: View {
    let palette: PulseThemePalette
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .background(palette.cardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(palette.cardBorder, lineWidth: 1)
            )
    }
}

private struct HeaderPill: View {
    let icon: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.9))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Color.white.opacity(0.06), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(hovering ? .primary : tint)
                .frame(width: 24, height: 24)
                .background(hovering ? Color.white.opacity(0.12) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(CrispPlainButtonStyle())
        .help(helpText)
        .onHover { hovering = $0 }
    }
}

// MARK: - 1. CPU & GPU Card

private struct CPUGPUCard: View {
    let snap: TelemetrySnapshot
    let history: [TelemetrySample]
    @ObservedObject var theme: ThemeManager
    let palette: PulseThemePalette

    var body: some View {
        let cpuAlert = theme.alertsEnabled && snap.cpu.totalUsage >= theme.cpuAlertThreshold

        DashboardCard(palette: palette) {
            VStack(alignment: .leading, spacing: 10) {
                // Top Telemetry Row
                HStack(alignment: .top, spacing: 16) {
                    // CPU Summary
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Label("CPU", systemImage: "cpu")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(cpuAlert ? palette.alertColor : palette.cpuColor)
                            Text(String(format: "%.1f%%", snap.cpu.totalUsage))
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .foregroundStyle(cpuAlert ? palette.alertColor : .primary)
                        }
                        HStack(spacing: 5) {
                            Text(String(format: "User %.0f%%", snap.cpu.userUsage))
                            Text("·")
                            Text(String(format: "Sys %.0f%%", snap.cpu.systemUsage))
                            Text("·")
                            Text(String(format: "P %.0f%%", snap.cpu.pCoreAverage))
                            Text("·")
                            Text(String(format: "E %.0f%%", snap.cpu.eCoreAverage))
                        }
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    Divider().frame(height: 36)

                    // GPU Summary
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Label("GPU", systemImage: "sparkles.rectangle.stack")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(palette.gpuColor)
                            Text(String(format: "%.0f%%", snap.gpu.deviceUtilization))
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .foregroundStyle(.primary)
                        }
                        HStack(spacing: 5) {
                            Text(String(format: "Ren %.0f%%", snap.gpu.rendererUtilization))
                            Text("·")
                            Text(String(format: "Til %.0f%%", snap.gpu.tilerUtilization))
                            if snap.gpu.inUseMemoryBytes > 0 {
                                Text("·")
                                Text("VRAM \(PulseFormat.bytes(snap.gpu.inUseMemoryBytes, decimals: 0))")
                            }
                        }
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer()

                    // Load Averages
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("LOAD AVG")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(String(format: "%.2f  %.2f  %.2f", snap.cpu.loadAverage.0, snap.cpu.loadAverage.1, snap.cpu.loadAverage.2))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                        Text("1m · 5m · 15m")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }

                // Live Swift Chart (CPU + GPU)
                Chart {
                    ForEach(history) { sample in
                        AreaMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Usage", sample.cpuTotal),
                            series: .value("Metric", "CPU")
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [palette.cpuColor.opacity(0.35), palette.cpuColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Usage", sample.cpuTotal),
                            series: .value("Metric", "CPU")
                        )
                        .foregroundStyle(palette.cpuColor)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Usage", sample.gpuTotal),
                            series: .value("Metric", "GPU")
                        )
                        .foregroundStyle(palette.gpuColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, dash: [4, 2]))
                        .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(Color.white.opacity(0.08))
                        AxisValueLabel {
                            if let num = val.as(Int.self) {
                                Text("\(num)%")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .frame(height: 82)

                // Legend + Per-Core P/E Grid
                HStack(spacing: 12) {
                    LegendDot(color: palette.cpuColor, label: "CPU Total")
                    LegendDot(color: palette.gpuColor, label: "GPU Utilization")
                    Spacer()
                    LegendDot(color: palette.cpuColor, label: "P-Cores (\(snap.cpu.pCoreCount))")
                    LegendDot(color: palette.eCoreColor, label: "E-Cores (\(snap.cpu.eCoreCount))")
                }

                // Per-Core Breakdown Grid (5 columns for compact 10-core M4 layout, adapts to any core count)
                let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: min(5, max(2, (snap.cpu.cores.count + 1) / 2)))
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(snap.cpu.cores) { core in
                        let barColor = core.cluster == .efficiency ? palette.eCoreColor : palette.cpuColor
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(core.label)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(barColor)
                                Spacer()
                                Text(String(format: "%.0f%%", core.usage))
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.9))
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.08))
                                    Capsule()
                                        .fill(barColor)
                                        .frame(width: max(2, geo.size.width * CGFloat(min(100, max(0, core.usage)) / 100.0)))
                                        .animation(.easeOut(duration: 0.25), value: core.usage)
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
    }
}

// MARK: - 2. Memory & Swap Card

private struct MemoryCard: View {
    let snap: TelemetrySnapshot
    @ObservedObject var theme: ThemeManager
    let palette: PulseThemePalette

    var body: some View {
        let mem = snap.memory
        let ramAlert = theme.alertsEnabled && mem.usedPercentage >= theme.ramAlertThreshold

        let pressureColor: Color = {
            switch mem.pressureLevel {
            case .normal: return palette.okColor
            case .warning: return palette.warningColor
            case .critical: return palette.alertColor
            }
        }()

        DashboardCard(palette: palette) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("MEMORY", systemImage: "memorychip")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ramAlert ? palette.alertColor : palette.ramColor)
                    Spacer()
                    Text(mem.pressureLevel.label)
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(pressureColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(pressureColor)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(PulseFormat.bytes(mem.usedBytes))
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .foregroundStyle(ramAlert ? palette.alertColor : .primary)
                    Text("/ \(PulseFormat.bytes(mem.totalBytes, decimals: 0))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f%%", mem.usedPercentage))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(ramAlert ? palette.alertColor : palette.ramColor)
                }

                // Segmented Memory Bar (App + Wired + Compressed + Cached)
                GeometryReader { geo in
                    let total = max(1.0, Double(mem.totalBytes))
                    let appW = geo.size.width * CGFloat(Double(mem.appBytes) / total)
                    let wiredW = geo.size.width * CGFloat(Double(mem.wiredBytes) / total)
                    let compW = geo.size.width * CGFloat(Double(mem.compressedBytes) / total)
                    let cacheW = geo.size.width * CGFloat(Double(mem.cachedBytes) / total)

                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white.opacity(0.08))
                        HStack(spacing: 1) {
                            if appW > 0 { Rectangle().fill(palette.ramColor).frame(width: appW) }
                            if wiredW > 0 { Rectangle().fill(palette.secondaryAccent).frame(width: wiredW) }
                            if compW > 0 { Rectangle().fill(palette.warningColor).frame(width: compW) }
                            if cacheW > 0 { Rectangle().fill(Color.white.opacity(0.24)).frame(width: cacheW) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .animation(.easeOut(duration: 0.25), value: mem.usedBytes)
                    }
                }
                .frame(height: 8)

                // Memory Breakdown Grid
                VStack(spacing: 4) {
                    MemoryStatRow(color: palette.ramColor, label: "App Memory", value: PulseFormat.bytes(mem.appBytes))
                    MemoryStatRow(color: palette.secondaryAccent, label: "Wired", value: PulseFormat.bytes(mem.wiredBytes))
                    MemoryStatRow(color: palette.warningColor, label: "Compressed", value: PulseFormat.bytes(mem.compressedBytes))
                    MemoryStatRow(color: Color.white.opacity(0.35), label: "Cached Files", value: PulseFormat.bytes(mem.cachedBytes))
                    MemoryStatRow(color: Color.white.opacity(0.12), label: "Available", value: PulseFormat.bytes(mem.availableBytes))
                }

                Divider().opacity(0.4)

                // Swap Bar
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Swap")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(mem.swapTotalBytes > 0
                            ? "\(PulseFormat.bytes(mem.swapUsedBytes)) / \(PulseFormat.bytes(mem.swapTotalBytes))"
                            : "0 B")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.85))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule()
                                .fill(palette.swapColor)
                                .frame(width: geo.size.width * CGFloat(min(100, max(0, mem.swapPercentage)) / 100.0))
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
    }
}

private struct MemoryStatRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.9))
        }
    }
}

// MARK: - 3. Storage / Disks Card

private struct DisksCard: View {
    let snap: TelemetrySnapshot
    let history: [TelemetrySample]
    let palette: PulseThemePalette

    var body: some View {
        DashboardCard(palette: palette) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("STORAGE", systemImage: "internaldrive")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.diskReadColor)
                    Spacer()
                    HStack(spacing: 8) {
                        Text("R \(PulseFormat.speed(snap.diskIO.readBytesPerSec, compact: true))")
                            .foregroundStyle(palette.diskReadColor)
                        Text("W \(PulseFormat.speed(snap.diskIO.writeBytesPerSec, compact: true))")
                            .foregroundStyle(palette.diskWriteColor)
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                }

                // Mini Disk I/O Chart
                Chart {
                    ForEach(history) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("MB/s", sample.diskReadMBs),
                            series: .value("IO", "Read")
                        )
                        .foregroundStyle(palette.diskReadColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))

                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("MB/s", sample.diskWriteMBs),
                            series: .value("IO", "Write")
                        )
                        .foregroundStyle(palette.diskWriteColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 32)
                .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))

                if snap.volumes.isEmpty {
                    Text("No mounted volumes detected")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(snap.volumes.prefix(4)) { vol in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: vol.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(vol.isInternal ? palette.primaryAccent : palette.diskWriteColor)
                                    Text(vol.name)
                                        .font(.system(size: 11, weight: .semibold))
                                        .lineLimit(1)
                                    Text(vol.isInternal ? "Internal" : "External")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.white.opacity(0.08), in: Capsule())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(String(format: "%.0f%%", vol.usedPercentage))
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                }

                                GeometryReader { geo in
                                    let barColor = vol.usedPercentage >= 90 ? palette.alertColor :
                                        (vol.isInternal ? palette.primaryAccent : palette.diskReadColor)
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.08))
                                        Capsule()
                                            .fill(barColor)
                                            .frame(width: max(3, geo.size.width * CGFloat(vol.usedPercentage / 100.0)))
                                    }
                                }
                                .frame(height: 5)

                                HStack {
                                    Text("\(PulseFormat.decimalBytes(vol.usedBytes)) used")
                                    Spacer()
                                    Text("\(PulseFormat.decimalBytes(vol.freeBytes)) free of \(PulseFormat.decimalBytes(vol.totalBytes, decimals: 0))")
                                }
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 4. Network Card

private struct NetworkCard: View {
    let snap: TelemetrySnapshot
    let history: [TelemetrySample]
    let palette: PulseThemePalette

    var body: some View {
        let net = snap.network

        DashboardCard(palette: palette) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("NETWORK", systemImage: "network")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.netDownColor)

                    Text("\(net.interfaceDisplayName) (\(net.activeInterface))")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.07), in: Capsule())
                        .foregroundStyle(.secondary)

                    Text(net.localIP)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.85))

                    Spacer()

                    Text("Session ↓ \(PulseFormat.bytes(net.sessionDownloadBytes))  ↑ \(PulseFormat.bytes(net.sessionUploadBytes))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.netDownColor)
                            Text(PulseFormat.speed(net.downloadBytesPerSec))
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                        }
                        Text("Peak \(PulseFormat.speed(net.peakDownloadBytesPerSec))")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.netUpColor)
                            Text(PulseFormat.speed(net.uploadBytesPerSec))
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                        }
                        Text("Peak \(PulseFormat.speed(net.peakUploadBytesPerSec))")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Chart {
                        ForEach(history) { sample in
                            AreaMark(
                                x: .value("Time", sample.timestamp),
                                y: .value("KB/s", sample.netDownKBps),
                                series: .value("Dir", "Down")
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [palette.netDownColor.opacity(0.32), palette.netDownColor.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Time", sample.timestamp),
                                y: .value("KB/s", sample.netDownKBps),
                                series: .value("Dir", "Down")
                            )
                            .foregroundStyle(palette.netDownColor)
                            .lineStyle(StrokeStyle(lineWidth: 1.7))
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Time", sample.timestamp),
                                y: .value("KB/s", sample.netUpKBps),
                                series: .value("Dir", "Up")
                            )
                            .foregroundStyle(palette.netUpColor)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                            .interpolationMethod(.monotone)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(minWidth: 220, maxWidth: .infinity, minHeight: 48, maxHeight: 48)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }
}

// MARK: - 5. Process Manager Card

private struct ProcessManagerCard: View {
    let processes: [ProcessMetric]
    let totalProcessCount: Int
    @Binding var searchText: String
    @Binding var sortKey: ProcessSortKey
    @Binding var sortDescending: Bool
    let palette: PulseThemePalette
    let onTerminate: (ProcessMetric) -> Void
    let onForceKill: (ProcessMetric) -> Void

    var body: some View {
        DashboardCard(palette: palette) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("PROCESSES", systemImage: "list.bullet.rectangle.portrait")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.primaryAccent)

                    Text("\(processes.count)/\(totalProcessCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Spacer()

                    // Search box
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        TextField("Filter PID, name, user…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11))
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(CrispPlainButtonStyle())
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .frame(width: 190)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                    // Sort Controls
                    Picker("", selection: $sortKey) {
                        ForEach(ProcessSortKey.allCases) { key in
                            Text(key.rawValue).tag(key)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 86)

                    Button {
                        sortDescending.toggle()
                    } label: {
                        Image(systemName: sortDescending ? "arrow.down" : "arrow.up")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CrispPlainButtonStyle())
                    .help(sortDescending ? "Sorted Descending" : "Sorted Ascending")
                }

                // Table Column Headers
                HStack(spacing: 8) {
                    Text("PID").frame(width: 46, alignment: .leading)
                    Text("PROGRAM").frame(maxWidth: .infinity, alignment: .leading)
                    Text("USER").frame(width: 78, alignment: .leading)
                    Text("MEM").frame(width: 62, alignment: .trailing)
                    Text("CPU %").frame(width: 52, alignment: .trailing)
                    Text("ACTION").frame(width: 48, alignment: .trailing)
                }
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

                Divider().opacity(0.35)

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 2) {
                        ForEach(processes) { proc in
                            ProcessRowView(
                                process: proc,
                                palette: palette,
                                onTerminate: { onTerminate(proc) },
                                onForceKill: { onForceKill(proc) }
                            )
                        }
                    }
                }
                .frame(height: 190)
            }
        }
    }
}

private struct ProcessRowView: View {
    let process: ProcessMetric
    let palette: PulseThemePalette
    let onTerminate: () -> Void
    let onForceKill: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text("\(process.id)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)

            VStack(alignment: .leading, spacing: 0) {
                Text(process.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(process.commandPath)

            Text(process.user)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 78, alignment: .leading)

            Text(PulseFormat.bytes(process.memoryBytes, decimals: 0))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: 62, alignment: .trailing)

            Text(String(format: "%.1f%%", process.cpuPercent))
                .font(.system(size: 10.5, weight: process.cpuPercent >= 25 ? .bold : .medium, design: .monospaced))
                .foregroundStyle(process.cpuPercent >= 50 ? palette.alertColor : (process.cpuPercent >= 15 ? palette.warningColor : palette.cpuColor))
                .frame(width: 52, alignment: .trailing)

            HStack(spacing: 4) {
                Button(action: onTerminate) {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isHovered ? palette.warningColor : .secondary.opacity(0.65))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CrispPlainButtonStyle())
                .help("Terminate (SIGTERM)")

                Button(action: onForceKill) {
                    Image(systemName: "bolt.slash.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isHovered ? palette.alertColor : .secondary.opacity(0.65))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CrispPlainButtonStyle())
                .help("Force Kill (SIGKILL)")
            }
            .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

private struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}

private struct CreatorFooterBar: View {
    let palette: PulseThemePalette
    @State private var hoverIG = false
    @State private var hoverGH = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                NSWorkspace.shared.open(CreatorInfo.instagramURL)
            } label: {
                HStack(spacing: 6) {
                    Text("by")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)

                    HStack(spacing: 4) {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.primaryAccent)
                        Text(CreatorInfo.handle)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(hoverIG ? .primary : .secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(hoverIG ? palette.primaryAccent.opacity(0.18) : Color.white.opacity(0.05))
                    )
                    .overlay(
                        Capsule().stroke(hoverIG ? palette.primaryAccent.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1)
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(CrispPlainButtonStyle())
            .onHover { hoverIG = $0 }
            .help("Open \(CreatorInfo.handle) on Instagram")

            Spacer()

            Button {
                NSWorkspace.shared.open(CreatorInfo.githubURL)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(CreatorInfo.versionLabel)
                        .font(.system(size: 10, design: .monospaced))
                }
                .foregroundStyle(hoverGH ? .primary : .tertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(CrispPlainButtonStyle())
            .onHover { hoverGH = $0 }
            .help("Open github.com/rabbyedits-ai")
        }
        .padding(.horizontal, 4)
    }
}
