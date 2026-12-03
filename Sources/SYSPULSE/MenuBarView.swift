import AppKit
import SwiftUI

// MARK: - Shared Menu Bar Metric Formatter

private enum MenuBarFormatter {
    struct MetricDescriptor {
        let kind: MenuBarMetricKind
        let style: MenuBarDisplayStyle
        let isAlert: Bool
        let label: String
        let primaryText: String
        let secondaryText: String?
        let percentage: Double
        let graphPoints: [Double]
        let graphSecondaryPoints: [Double]?
        let coreBars: [Double]?
        let defaultAccent: Color
    }

    @MainActor
    static func describe(
        item: MenuBarItemConfig,
        snapshot: TelemetrySnapshot,
        history: [TelemetrySample],
        sparklineCPU: [Double],
        theme: ThemeManager
    ) -> MetricDescriptor {
        let palette = theme.palette

        switch item.kind {
        case .cpu:
            let val = snapshot.cpu.totalUsage
            let isAlert = theme.alertsEnabled && val >= theme.cpuAlertThreshold
            let pts = sparklineCPU.isEmpty ? [val] : sparklineCPU
            let coreVals = snapshot.cpu.cores.map(\.usage)
            return MetricDescriptor(
                kind: .cpu,
                style: item.style,
                isAlert: isAlert,
                label: "CPU",
                primaryText: String(format: "%.0f%%", val),
                secondaryText: nil,
                percentage: val,
                graphPoints: pts,
                graphSecondaryPoints: nil,
                coreBars: coreVals.isEmpty ? nil : coreVals,
                defaultAccent: palette.cpuColor
            )

        case .gpu:
            let val = snapshot.gpu.deviceUtilization
            let pts = history.suffix(20).map(\.gpuTotal)
            return MetricDescriptor(
                kind: .gpu,
                style: item.style,
                isAlert: false,
                label: "GPU",
                primaryText: String(format: "%.0f%%", val),
                secondaryText: nil,
                percentage: val,
                graphPoints: pts.isEmpty ? [val] : pts,
                graphSecondaryPoints: nil,
                coreBars: [snapshot.gpu.deviceUtilization, snapshot.gpu.rendererUtilization, snapshot.gpu.tilerUtilization],
                defaultAccent: palette.gpuColor
            )

        case .memory:
            let pct = snapshot.memory.usedPercentage
            let isAlert = theme.alertsEnabled && pct >= theme.ramAlertThreshold
            let usedGB = Double(snapshot.memory.usedBytes) / 1_073_741_824.0
            let totalGB = Double(snapshot.memory.totalBytes) / 1_073_741_824.0
            let text: String
            switch theme.memoryMenuFormat {
            case .percentage:
                text = String(format: "%.0f%%", pct)
            case .usedGB:
                text = String(format: "%.1fG", usedGB)
            case .usedTotal:
                text = String(format: "%.1f/%.0fG", usedGB, totalGB)
            case .both:
                text = String(format: "%.1fG %.0f%%", usedGB, pct)
            }
            let pts = history.suffix(20).map(\.memoryPercent)
            return MetricDescriptor(
                kind: .memory,
                style: item.style,
                isAlert: isAlert,
                label: "MEM",
                primaryText: text,
                secondaryText: nil,
                percentage: pct,
                graphPoints: pts.isEmpty ? [pct] : pts,
                graphSecondaryPoints: nil,
                coreBars: nil,
                defaultAccent: palette.ramColor
            )

        case .network:
            let netFmt = theme.menuBarNetworkFormat
            let downRaw = PulseFormat.speed(snapshot.network.downloadBytesPerSec, compact: netFmt.isCompact)
            let upRaw = PulseFormat.speed(snapshot.network.uploadBytesPerSec, compact: netFmt.isCompact)
            let topLine: String
            let bottomLine: String
            if netFmt.showArrows {
                let sep = netFmt.isCompact ? "" : " "
                topLine = "↓\(sep)\(downRaw)"
                bottomLine = "↑\(sep)\(upRaw)"
            } else {
                topLine = downRaw
                bottomLine = upRaw
            }
            let downPts = normalizeSeries(history.suffix(20).map(\.netDownKBps), minScale: 100)
            let upPts = normalizeSeries(history.suffix(20).map(\.netUpKBps), minScale: 100)
            let currentNorm = max(downPts.last ?? 0, upPts.last ?? 0)
            return MetricDescriptor(
                kind: .network,
                style: item.style,
                isAlert: false,
                label: "NET",
                primaryText: topLine,
                secondaryText: bottomLine,
                percentage: currentNorm,
                graphPoints: downPts,
                graphSecondaryPoints: upPts,
                coreBars: nil,
                defaultAccent: palette.netDownColor
            )

        case .temperature:
            let socTemp = snapshot.thermal.socTempCelsius
            let isAlert = theme.alertsEnabled && (
                (socTemp ?? 0) >= theme.tempAlertThreshold ||
                snapshot.thermal.thermalState == .critical ||
                snapshot.thermal.thermalState == .serious
            )
            let text = socTemp.map { theme.temperatureUnit.format($0) } ?? snapshot.thermal.thermalStateLabel
            let normalized = socTemp.map { min(100, max(0, ($0 - 20.0) / 85.0 * 100.0)) } ?? 25.0
            return MetricDescriptor(
                kind: .temperature,
                style: item.style,
                isAlert: isAlert,
                label: "TEMP",
                primaryText: text,
                secondaryText: nil,
                percentage: normalized,
                graphPoints: [normalized],
                graphSecondaryPoints: nil,
                coreBars: nil,
                defaultAccent: palette.warningColor
            )

        case .diskIO:
            let compact = theme.menuBarNetworkFormat.isCompact
            let rStr = PulseFormat.speed(snapshot.diskIO.readBytesPerSec, compact: compact)
            let wStr = PulseFormat.speed(snapshot.diskIO.writeBytesPerSec, compact: compact)
            let rPts = normalizeSeries(history.suffix(20).map(\.diskReadMBs), minScale: 20)
            let wPts = normalizeSeries(history.suffix(20).map(\.diskWriteMBs), minScale: 20)
            let currentNorm = max(rPts.last ?? 0, wPts.last ?? 0)
            return MetricDescriptor(
                kind: .diskIO,
                style: item.style,
                isAlert: false,
                label: "DISK",
                primaryText: "R \(rStr)",
                secondaryText: "W \(wStr)",
                percentage: currentNorm,
                graphPoints: rPts,
                graphSecondaryPoints: wPts,
                coreBars: nil,
                defaultAccent: palette.diskReadColor
            )

        case .diskSpace:
            let rootVol = snapshot.volumes.first(where: { $0.isInternal }) ?? snapshot.volumes.first
            let usedPct = rootVol?.usedPercentage ?? 0
            let freeStr = rootVol.map { PulseFormat.decimalBytes($0.freeBytes, decimals: 0) } ?? "—"
            let isAlert = theme.alertsEnabled && usedPct >= 92
            return MetricDescriptor(
                kind: .diskSpace,
                style: item.style,
                isAlert: isAlert,
                label: "SSD",
                primaryText: item.style == .stackedLabel || item.style == .compactText ? freeStr : String(format: "%.0f%%", usedPct),
                secondaryText: nil,
                percentage: usedPct,
                graphPoints: [usedPct],
                graphSecondaryPoints: nil,
                coreBars: nil,
                defaultAccent: palette.primaryAccent
            )
        }
    }

    static func resolveColor(
        for desc: MetricDescriptor,
        mode: MenuBarColorMode,
        primaryText: Color,
        palette: PulseThemePalette
    ) -> Color {
        if desc.isAlert { return palette.alertColor }
        switch mode {
        case .monochrome:
            return primaryText
        case .themeAccents:
            return desc.defaultAccent
        case .trafficLight:
            if desc.percentage >= 80 { return palette.alertColor }
            if desc.percentage >= 55 { return palette.warningColor }
            return palette.okColor
        }
    }

    private static func normalizeSeries(_ values: [Double], minScale: Double) -> [Double] {
        let peak = max(minScale, values.max() ?? minScale)
        return values.map { min(100, max(0, ($0 / peak) * 100.0)) }
    }
}

// MARK: - Retina Menu Bar Image Renderer

@MainActor
enum MenuBarStatusRenderer {
    private static var symbolCache: [String: NSImage] = [:]

    static func renderStatusImage(
        snapshot: TelemetrySnapshot,
        history: [TelemetrySample],
        sparklineCPU: [Double],
        theme: ThemeManager,
        appearance: NSAppearance?
    ) -> NSImage {
        let isDarkMenuBar = appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let primaryTextColor: NSColor = isDarkMenuBar ? .white : NSColor(white: 0.08, alpha: 1.0)
        let mutedTextColor: NSColor = isDarkMenuBar
            ? NSColor.white.withAlphaComponent(0.74)
            : NSColor.black.withAlphaComponent(0.62)
        let trackColor: NSColor = isDarkMenuBar
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.15)

        let palette = theme.palette
        let enabledItems = theme.menuBarItems.filter(\.isEnabled)

        if enabledItems.isEmpty {
            return renderFallbackPulseIcon(color: primaryTextColor)
        }

        let height: CGFloat = 22.0
        let itemGap = theme.menuBarSpacing.gapPoints
        let horizontalPad: CGFloat = 4.0

        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
        let stackedValueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.6, weight: .bold)
        let stackedLabelFont = NSFont.systemFont(ofSize: 7.4, weight: .bold)
        let inlineLabelFont = NSFont.systemFont(ofSize: 9.5, weight: .bold)
        let dualRowFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)

        struct LayoutItem {
            let desc: MenuBarFormatter.MetricDescriptor
            let accentNS: NSColor
            let width: CGFloat
        }

        var layoutItems: [LayoutItem] = []
        layoutItems.reserveCapacity(enabledItems.count)

        for item in enabledItems {
            let desc = MenuBarFormatter.describe(
                item: item,
                snapshot: snapshot,
                history: history,
                sparklineCPU: sparklineCPU,
                theme: theme
            )
            let resolvedSwiftColor = MenuBarFormatter.resolveColor(
                for: desc,
                mode: theme.menuBarColorMode,
                primaryText: isDarkMenuBar ? .white : Color(white: 0.08),
                palette: palette
            )
            let accentNS = NSColor(resolvedSwiftColor)
            let width = measureSegmentWidth(
                desc: desc,
                valueFont: valueFont,
                stackedValueFont: stackedValueFont,
                stackedLabelFont: stackedLabelFont,
                inlineLabelFont: inlineLabelFont,
                dualRowFont: dualRowFont
            )
            layoutItems.append(LayoutItem(desc: desc, accentNS: accentNS, width: width))
        }

        let totalWidth = horizontalPad * 2
            + layoutItems.reduce(0) { $0 + $1.width }
            + CGFloat(max(0, layoutItems.count - 1)) * itemGap

        let image = NSImage(size: NSSize(width: ceil(totalWidth), height: height))
        image.lockFocus()
        defer { image.unlockFocus() }

        var cursorX = horizontalPad

        for (idx, entry) in layoutItems.enumerated() {
            let desc = entry.desc
            let isMonochrome = (theme.menuBarColorMode == .monochrome) && !desc.isAlert
            let valueColor = desc.isAlert ? NSColor.systemRed : primaryTextColor
            let labelColor = desc.isAlert
                ? NSColor.systemRed
                : (isMonochrome ? mutedTextColor : entry.accentNS.withAlphaComponent(0.9))

            var x = cursorX

            switch desc.style {
            case .stackedLabel:
                if let secondary = desc.secondaryText {
                    let topW = textWidth(desc.primaryText, font: dualRowFont)
                    let botW = textWidth(secondary, font: dualRowFont)
                    let maxW = max(topW, botW)
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x + (maxW - topW), y: 11.2))
                    drawText(secondary, font: dualRowFont, color: desc.isAlert ? NSColor.systemRed : (isMonochrome ? primaryTextColor : mutedTextColor), at: CGPoint(x: x + (maxW - botW), y: 1.4))
                } else {
                    drawText(desc.label, font: stackedLabelFont, color: labelColor, at: CGPoint(x: x, y: 12.1))
                    drawText(desc.primaryText, font: stackedValueFont, color: valueColor, at: CGPoint(x: x, y: 1.2))
                }

            case .stackedGraph:
                if let secondary = desc.secondaryText {
                    drawEqualizerBars(
                        values: [desc.graphPoints.last ?? 0, desc.graphSecondaryPoints?.last ?? 0],
                        in: CGRect(x: x, y: 3.5, width: 10.0, height: 15.0),
                        color: entry.accentNS,
                        trackColor: trackColor
                    )
                    x += 13.5
                    let topW = textWidth(desc.primaryText, font: dualRowFont)
                    let botW = textWidth(secondary, font: dualRowFont)
                    let maxW = max(topW, botW)
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x + (maxW - topW), y: 11.2))
                    drawText(secondary, font: dualRowFont, color: mutedTextColor, at: CGPoint(x: x + (maxW - botW), y: 1.4))
                } else {
                    let bars = desc.coreBars ?? [desc.percentage]
                    let barW: CGFloat = bars.count > 4 ? 18.0 : 12.0
                    drawEqualizerBars(
                        values: bars,
                        in: CGRect(x: x, y: 3.5, width: barW, height: 15.0),
                        color: entry.accentNS,
                        trackColor: trackColor
                    )
                    x += barW + 4.0
                    drawText(desc.label, font: stackedLabelFont, color: labelColor, at: CGPoint(x: x, y: 12.1))
                    drawText(desc.primaryText, font: stackedValueFont, color: valueColor, at: CGPoint(x: x, y: 1.2))
                }

            case .compactText:
                if let secondary = desc.secondaryText {
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x, y: 11.2))
                    drawText(secondary, font: dualRowFont, color: mutedTextColor, at: CGPoint(x: x, y: 1.4))
                } else {
                    drawText(desc.label, font: inlineLabelFont, color: labelColor, at: CGPoint(x: x, y: 5.5))
                    x += textWidth(desc.label, font: inlineLabelFont) + 3.0
                    drawText(desc.primaryText, font: valueFont, color: valueColor, at: CGPoint(x: x, y: 4.5))
                }

            case .iconAndText:
                let iconRect = CGRect(x: x, y: 4.5, width: 13, height: 13)
                drawSymbol(desc.kind.sfSymbol, in: iconRect, color: entry.accentNS)
                x += 15.5
                if let secondary = desc.secondaryText {
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x, y: 11.2))
                    drawText(secondary, font: dualRowFont, color: mutedTextColor, at: CGPoint(x: x, y: 1.4))
                } else {
                    drawText(desc.primaryText, font: valueFont, color: valueColor, at: CGPoint(x: x, y: 4.5))
                }

            case .miniGraph:
                let graphWidth: CGFloat = 24.0
                let graphRect = CGRect(x: x, y: 4.0, width: graphWidth, height: 14.0)
                drawSparkline(
                    points: desc.graphPoints,
                    secondaryPoints: desc.graphSecondaryPoints,
                    in: graphRect,
                    strokeColor: entry.accentNS,
                    secondaryColor: NSColor(palette.netUpColor),
                    trackColor: trackColor
                )
                x += graphWidth + 4.0
                if let secondary = desc.secondaryText {
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x, y: 11.2))
                    drawText(secondary, font: dualRowFont, color: mutedTextColor, at: CGPoint(x: x, y: 1.4))
                } else {
                    drawText(desc.primaryText, font: valueFont, color: valueColor, at: CGPoint(x: x, y: 4.5))
                }

            case .barGauge:
                let bars = desc.coreBars ?? levelLadder(desc.percentage)
                let barW: CGFloat = bars.count > 6 ? 22.0 : 16.0
                drawEqualizerBars(
                    values: bars,
                    in: CGRect(x: x, y: 4.0, width: barW, height: 14.0),
                    color: entry.accentNS,
                    trackColor: trackColor
                )
                x += barW + 4.0
                if let secondary = desc.secondaryText {
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x, y: 11.2))
                    drawText(secondary, font: dualRowFont, color: mutedTextColor, at: CGPoint(x: x, y: 1.4))
                } else {
                    drawText(desc.primaryText, font: valueFont, color: valueColor, at: CGPoint(x: x, y: 4.5))
                }

            case .ringGauge:
                let ringRect = CGRect(x: x, y: 4.0, width: 14.0, height: 14.0)
                drawRingGauge(
                    percentage: desc.percentage,
                    in: ringRect,
                    color: entry.accentNS,
                    trackColor: trackColor
                )
                x += 17.5
                if let secondary = desc.secondaryText {
                    drawText(desc.primaryText, font: dualRowFont, color: valueColor, at: CGPoint(x: x, y: 11.2))
                    drawText(secondary, font: dualRowFont, color: mutedTextColor, at: CGPoint(x: x, y: 1.4))
                } else {
                    drawText(desc.primaryText, font: valueFont, color: valueColor, at: CGPoint(x: x, y: 4.5))
                }

            case .pillBadge:
                let pillRect = CGRect(x: x, y: 2.0, width: entry.width, height: 18.0)
                let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5.5, yRadius: 5.5)
                entry.accentNS.withAlphaComponent(isDarkMenuBar ? 0.20 : 0.14).setFill()
                pillPath.fill()
                entry.accentNS.withAlphaComponent(0.45).setStroke()
                pillPath.lineWidth = 0.75
                pillPath.stroke()

                var innerX = x + 5.0
                drawSymbol(desc.kind.sfSymbol, in: CGRect(x: innerX, y: 5.0, width: 11.5, height: 11.5), color: entry.accentNS)
                innerX += 14.0
                if let secondary = desc.secondaryText {
                    let combo = "\(desc.primaryText) \(secondary)"
                    drawText(combo, font: dualRowFont, color: valueColor, at: CGPoint(x: innerX, y: 5.5))
                } else {
                    drawText(desc.primaryText, font: valueFont, color: valueColor, at: CGPoint(x: innerX, y: 4.5))
                }
            }

            cursorX += entry.width
            if idx < layoutItems.count - 1 {
                if theme.menuBarShowDividers {
                    let divX = cursorX + itemGap / 2.0
                    trackColor.setFill()
                    NSBezierPath(rect: CGRect(x: divX, y: 5.5, width: 0.75, height: 11.0)).fill()
                }
                cursorX += itemGap
            }
        }

        image.isTemplate = false
        return image
    }

    // MARK: - Measurement & Drawing Helpers

    private static func measureSegmentWidth(
        desc: MenuBarFormatter.MetricDescriptor,
        valueFont: NSFont,
        stackedValueFont: NSFont,
        stackedLabelFont: NSFont,
        inlineLabelFont: NSFont,
        dualRowFont: NSFont
    ) -> CGFloat {
        let dualW: CGFloat? = desc.secondaryText.map {
            max(textWidth(desc.primaryText, font: dualRowFont), textWidth($0, font: dualRowFont))
        }
        let inlineTextW = dualW ?? textWidth(desc.primaryText, font: valueFont)

        switch desc.style {
        case .stackedLabel:
            if let dualW { return ceil(dualW) }
            let lblW = textWidth(desc.label, font: stackedLabelFont)
            let valW = textWidth(desc.primaryText, font: stackedValueFont)
            return ceil(max(lblW, valW))

        case .stackedGraph:
            if let dualW { return ceil(13.5 + dualW) }
            let bars = desc.coreBars ?? [desc.percentage]
            let barW: CGFloat = bars.count > 4 ? 18.0 : 12.0
            let lblW = textWidth(desc.label, font: stackedLabelFont)
            let valW = textWidth(desc.primaryText, font: stackedValueFont)
            return ceil(barW + 4.0 + max(lblW, valW))

        case .compactText:
            if let dualW { return ceil(dualW) }
            return ceil(textWidth(desc.label, font: inlineLabelFont) + 3.0 + inlineTextW)

        case .iconAndText:
            return ceil(15.5 + inlineTextW)

        case .miniGraph:
            return ceil(24.0 + 4.0 + inlineTextW)

        case .barGauge:
            let bars = desc.coreBars ?? levelLadder(desc.percentage)
            let barW: CGFloat = bars.count > 6 ? 22.0 : 16.0
            return ceil(barW + 4.0 + inlineTextW)

        case .ringGauge:
            return ceil(17.5 + inlineTextW)

        case .pillBadge:
            if let secondary = desc.secondaryText {
                let comboW = textWidth("\(desc.primaryText) \(secondary)", font: dualRowFont)
                return ceil(5.0 + 14.0 + comboW + 5.0)
            }
            return ceil(5.0 + 14.0 + textWidth(desc.primaryText, font: valueFont) + 5.0)
        }
    }

    private static func levelLadder(_ percentage: Double) -> [Double] {
        let clamped = min(100, max(0, percentage))
        return (0..<5).map { idx in
            let threshold = Double(idx) * 20.0
            if clamped <= threshold { return 12 }
            let slice = min(20.0, clamped - threshold) / 20.0
            return max(18, slice * 100.0)
        }
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func drawText(_ text: String, font: NSFont, color: NSColor, at origin: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }

    private static func drawSymbol(_ name: String, in rect: CGRect, color: NSColor) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let key = String(
            format: "%@|%.1f|%.2f|%.2f|%.2f|%.2f",
            name,
            rect.width,
            srgb.redComponent,
            srgb.greenComponent,
            srgb.blueComponent,
            srgb.alphaComponent
        )
        if let cached = symbolCache[key] {
            cached.draw(in: rect)
            return
        }

        let config = NSImage.SymbolConfiguration(pointSize: rect.width * 0.85, weight: .semibold)
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }

        let tinted = NSImage(size: rect.size)
        tinted.lockFocus()
        sym.draw(in: CGRect(origin: .zero, size: rect.size))
        color.set()
        CGRect(origin: .zero, size: rect.size).fill(using: .sourceAtop)
        tinted.unlockFocus()
        if symbolCache.count > 96 {
            symbolCache.removeAll()
        }
        symbolCache[key] = tinted
        tinted.draw(in: rect)
    }

    private static func drawEqualizerBars(values: [Double], in rect: CGRect, color: NSColor, trackColor: NSColor) {
        let count = max(1, min(10, values.count))
        let spacing: CGFloat = count > 6 ? 0.8 : 1.2
        let totalSpacing = spacing * CGFloat(max(0, count - 1))
        let barW = max(1.2, (rect.width - totalSpacing) / CGFloat(count))

        for i in 0..<count {
            let x = rect.minX + CGFloat(i) * (barW + spacing)
            let trackRect = CGRect(x: x, y: rect.minY, width: barW, height: rect.height)
            trackColor.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: trackRect, xRadius: 0.75, yRadius: 0.75).fill()

            let pct = min(100, max(0, values[i])) / 100.0
            let h = max(1.8, rect.height * CGFloat(pct))
            let barRect = CGRect(x: x, y: rect.minY, width: barW, height: h)
            color.setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 0.75, yRadius: 0.75).fill()
        }
    }

    private static func drawRingGauge(percentage: Double, in rect: CGRect, color: NSColor, trackColor: NSColor) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2.0 - 1.2
        let lineWidth: CGFloat = 2.0

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        trackColor.setStroke()
        track.stroke()

        let pct = min(100, max(2, percentage)) / 100.0
        let startDeg: CGFloat = 90.0
        let endDeg: CGFloat = 90.0 - CGFloat(pct) * 360.0
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: startDeg, endAngle: endDeg, clockwise: true)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }

    private static func drawSparkline(
        points: [Double],
        secondaryPoints: [Double]?,
        in rect: CGRect,
        strokeColor: NSColor,
        secondaryColor: NSColor,
        trackColor: NSColor
    ) {
        let bgPath = NSBezierPath(roundedRect: rect, xRadius: 3.0, yRadius: 3.0)
        trackColor.withAlphaComponent(0.35).setFill()
        bgPath.fill()

        guard !points.isEmpty else { return }

        let inset = rect.insetBy(dx: 1.5, dy: 2.0)
        drawCurve(points: points, in: inset, color: strokeColor, fillAlpha: 0.25)
        if let secondaryPoints, !secondaryPoints.isEmpty {
            drawCurve(points: secondaryPoints, in: inset, color: secondaryColor, fillAlpha: 0.14)
        }
    }

    private static func drawCurve(points: [Double], in rect: CGRect, color: NSColor, fillAlpha: CGFloat) {
        let count = points.count
        if count == 1 {
            let ratio = CGFloat(min(100, max(0, points[0])) / 100.0)
            let barH = max(2.0, rect.height * ratio)
            color.setFill()
            NSBezierPath(roundedRect: CGRect(x: rect.minX + 2, y: rect.minY, width: rect.width - 4, height: barH), xRadius: 1.5, yRadius: 1.5).fill()
            return
        }

        let line = NSBezierPath()
        let fill = NSBezierPath()
        let stepX = rect.width / CGFloat(max(1, count - 1))

        for (i, raw) in points.enumerated() {
            let norm = CGFloat(min(100, max(0, raw)) / 100.0)
            let x = rect.minX + CGFloat(i) * stepX
            let y = rect.minY + norm * rect.height
            let pt = CGPoint(x: x, y: y)
            if i == 0 {
                line.move(to: pt)
                fill.move(to: CGPoint(x: x, y: rect.minY))
                fill.line(to: pt)
            } else {
                line.line(to: pt)
                fill.line(to: pt)
            }
        }

        fill.line(to: CGPoint(x: rect.maxX, y: rect.minY))
        fill.close()

        color.withAlphaComponent(fillAlpha).setFill()
        fill.fill()

        line.lineWidth = 1.35
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        color.setStroke()
        line.stroke()
    }

    private static func renderFallbackPulseIcon(color: NSColor) -> NSImage {
        let size = NSSize(width: 22, height: 22)
        let image = NSImage(size: size)
        image.lockFocus()
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 3, y: 11))
        path.line(to: CGPoint(x: 7, y: 11))
        path.line(to: CGPoint(x: 9.5, y: 17))
        path.line(to: CGPoint(x: 12.5, y: 5))
        path.line(to: CGPoint(x: 15, y: 11))
        path.line(to: CGPoint(x: 19, y: 11))
        path.lineWidth = 1.8
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
        image.unlockFocus()
        image.isTemplate = true
        return image
    }
}

// MARK: - Live SwiftUI Preview Strip (Settings -> Menu Bar)

struct MenuBarPreviewStrip: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var theme: ThemeManager

    var body: some View {
        let palette = theme.palette
        let enabled = theme.menuBarItems.filter(\.isEnabled)

        HStack(spacing: theme.menuBarSpacing.gapPoints) {
            if enabled.isEmpty {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Pulse Icon Only")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(enabled.enumerated()), id: \.element.id) { idx, item in
                    let desc = MenuBarFormatter.describe(
                        item: item,
                        snapshot: monitor.snapshot,
                        history: monitor.history,
                        sparklineCPU: monitor.cpuSparkline,
                        theme: theme
                    )
                    let tint = MenuBarFormatter.resolveColor(
                        for: desc,
                        mode: theme.menuBarColorMode,
                        primaryText: .white,
                        palette: palette
                    )
                    previewWidget(desc, tint: tint, palette: palette)
                    if idx < enabled.count - 1 && theme.menuBarShowDividers {
                        Divider().frame(height: 12)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func previewWidget(_ desc: MenuBarFormatter.MetricDescriptor, tint: Color, palette: PulseThemePalette) -> some View {
        let isMonochrome = (theme.menuBarColorMode == .monochrome) && !desc.isAlert
        let valColor: Color = desc.isAlert ? palette.alertColor : .primary
        let lblColor: Color = desc.isAlert ? palette.alertColor : (isMonochrome ? .secondary : tint.opacity(0.92))

        switch desc.style {
        case .stackedLabel:
            if let secondary = desc.secondaryText {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(desc.primaryText).foregroundStyle(valColor)
                    Text(secondary).foregroundStyle(isMonochrome ? .primary : .secondary)
                }
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
            } else {
                VStack(alignment: .leading, spacing: -1) {
                    Text(desc.label)
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(lblColor)
                    Text(desc.primaryText)
                        .font(.system(size: 10.6, weight: .bold, design: .monospaced))
                        .foregroundStyle(valColor)
                }
            }

        case .stackedGraph:
            HStack(spacing: 4) {
                MiniPreviewBars(color: tint, values: desc.coreBars ?? [desc.percentage])
                    .frame(width: (desc.coreBars?.count ?? 1) > 4 ? 18 : 12, height: 15)
                if let secondary = desc.secondaryText {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(desc.primaryText).foregroundStyle(valColor)
                        Text(secondary).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                } else {
                    VStack(alignment: .leading, spacing: -1) {
                        Text(desc.label)
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(lblColor)
                        Text(desc.primaryText)
                            .font(.system(size: 10.6, weight: .bold, design: .monospaced))
                            .foregroundStyle(valColor)
                    }
                }
            }

        case .compactText:
            if let secondary = desc.secondaryText {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(desc.primaryText).foregroundStyle(valColor)
                    Text(secondary).foregroundStyle(.secondary)
                }
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
            } else {
                HStack(spacing: 3) {
                    Text(desc.label)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(lblColor)
                    Text(desc.primaryText)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(valColor)
                }
            }

        case .iconAndText:
            HStack(spacing: 4) {
                Image(systemName: desc.kind.sfSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                previewTextBody(desc, valColor: valColor)
            }

        case .miniGraph:
            HStack(spacing: 4) {
                MiniPreviewSparkline(color: tint, points: desc.graphPoints)
                    .frame(width: 24, height: 14)
                previewTextBody(desc, valColor: valColor)
            }

        case .barGauge:
            HStack(spacing: 4) {
                let bars = desc.coreBars ?? (0..<5).map { i in min(100, max(12, desc.percentage - Double(i) * 15)) }
                MiniPreviewBars(color: tint, values: bars)
                    .frame(width: bars.count > 6 ? 22 : 16, height: 14)
                previewTextBody(desc, valColor: valColor)
            }

        case .ringGauge:
            HStack(spacing: 4) {
                MiniPreviewRing(color: tint, percentage: desc.percentage)
                    .frame(width: 14, height: 14)
                previewTextBody(desc, valColor: valColor)
            }

        case .pillBadge:
            HStack(spacing: 4) {
                Image(systemName: desc.kind.sfSymbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                if let secondary = desc.secondaryText {
                    Text("\(desc.primaryText) \(secondary)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(valColor)
                } else {
                    Text(desc.primaryText)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(valColor)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .stroke(tint.opacity(0.45), lineWidth: 0.75)
            )
        }
    }

    @ViewBuilder
    private func previewTextBody(_ desc: MenuBarFormatter.MetricDescriptor, valColor: Color) -> some View {
        if let secondary = desc.secondaryText {
            VStack(alignment: .trailing, spacing: 0) {
                Text(desc.primaryText).foregroundStyle(valColor)
                Text(secondary).foregroundStyle(.secondary)
            }
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
        } else {
            Text(desc.primaryText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(valColor)
        }
    }
}

private struct MiniPreviewBars: View {
    let color: Color
    let values: [Double]

    var body: some View {
        Canvas { ctx, size in
            let count = max(1, min(10, values.count))
            let spacing: CGFloat = count > 6 ? 0.8 : 1.2
            let barW = max(1.2, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            for i in 0..<count {
                let x = CGFloat(i) * (barW + spacing)
                ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: barW, height: size.height), cornerRadius: 0.75), with: .color(Color.white.opacity(0.15)))
                let h = max(2.0, size.height * CGFloat(min(100, max(0, values[i])) / 100.0))
                ctx.fill(Path(roundedRect: CGRect(x: x, y: size.height - h, width: barW, height: h), cornerRadius: 0.75), with: .color(color))
            }
        }
    }
}

private struct MiniPreviewRing: View {
    let color: Color
    let percentage: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: 2)
            Circle()
                .trim(from: 0, to: CGFloat(min(100, max(3, percentage)) / 100.0))
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

private struct MiniPreviewSparkline: View {
    let color: Color
    let points: [Double]

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Color.white.opacity(0.08)))
            guard points.count > 1 else { return }

            var line = Path()
            var fill = Path()
            let stepX = (size.width - 4) / CGFloat(points.count - 1)
            for (i, val) in points.enumerated() {
                let norm = CGFloat(min(100, max(0, val)) / 100.0)
                let x = 2 + CGFloat(i) * stepX
                let y = size.height - 2 - norm * (size.height - 4)
                if i == 0 {
                    line.move(to: CGPoint(x: x, y: y))
                    fill.move(to: CGPoint(x: x, y: size.height - 2))
                    fill.addLine(to: CGPoint(x: x, y: y))
                } else {
                    line.addLine(to: CGPoint(x: x, y: y))
                    fill.addLine(to: CGPoint(x: x, y: y))
                }
            }
            fill.addLine(to: CGPoint(x: size.width - 2, y: size.height - 2))
            fill.closeSubpath()

            ctx.fill(fill, with: .color(color.opacity(0.25)))
            ctx.stroke(line, with: .color(color), lineWidth: 1.3)
        }
    }
}
