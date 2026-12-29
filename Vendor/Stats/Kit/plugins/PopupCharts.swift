//
//  PopupCharts.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 17/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//
// swiftlint:disable file_length

import AppKit
import QuartzCore

/// Popup charts draw directly with AppKit appearance-aware colors. Chart
/// histories and scaling remain shared with the SwiftUI settings preview.
public struct PopupColorValue {
    public let value: Double
    public let color: NSColor?

    public init(_ value: Double, color: NSColor? = nil) {
        self.value = value.isFinite ? value : 0
        self.color = color
    }
}

private func drawToolTip(_ frame: NSRect, _ point: CGPoint, value: String, subtitle: String? = nil) {
    guard !value.isEmpty else { return }

    let compact = frame.height < 100 || frame.width < 220
    let margin: CGFloat = compact ? 3 : 6
    let available = frame.insetBy(dx: margin, dy: margin)
    let paddingX: CGFloat = compact ? 6 : 10
    let paddingY: CGFloat = compact ? 3 : 7
    let spacing: CGFloat = compact ? 1 : 3
    let gap: CGFloat = compact ? 8 : 12

    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail

    let valueString = NSAttributedString(string: value, attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: compact ? 11 : 12, weight: .semibold),
        .foregroundColor: NSColor.labelColor,
        .paragraphStyle: paragraph
    ])

    let subtitleString = NSAttributedString(string: subtitle ?? "", attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: compact ? 9 : 10, weight: .regular),
        .foregroundColor: NSColor.secondaryLabelColor,
        .paragraphStyle: paragraph
    ])

    let valueHeight = ceil(valueString.size().height)
    let subtitleHeight = ceil(subtitleString.size().height)
    let showSubtitle = subtitle != nil && valueHeight + subtitleHeight + spacing + paddingY*2 <= available.height

    let width = min(
        ceil(max(valueString.size().width, showSubtitle ? subtitleString.size().width : 0)) + paddingX*2,
        available.width
    )
    let height = valueHeight + (showSubtitle ? subtitleHeight + spacing : 0) + paddingY*2
    guard width > paddingX*2, height <= available.height else { return }

    let x = point.x + width + gap > available.maxX ? point.x - width - gap : point.x + gap
    let y = point.y + height + gap > available.maxY ? point.y - height - gap : point.y + gap
    let rect = CGRect(
        x: max(available.minX, min(x, available.maxX - width)),
        y: max(available.minY, min(y, available.maxY - height)),
        width: width,
        height: height
    )

    let radius: CGFloat = compact ? 6 : 8
    let box = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
    shadow.shadowBlurRadius = compact ? 4 : 8
    shadow.shadowOffset = NSSize(width: 0, height: compact ? -1 : -2)
    shadow.set()

    NSColor.windowBackgroundColor.setFill()
    box.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSColor.separatorColor.setStroke()
    box.lineWidth = 0.5
    box.stroke()

    valueString.draw(in: CGRect(
        x: rect.minX+paddingX,
        y: rect.maxY-paddingY-valueHeight,
        width: width-paddingX*2,
        height: valueHeight
    ))
    if showSubtitle {
        subtitleString.draw(in: CGRect(
            x: rect.minX+paddingX,
            y: rect.minY+paddingY,
            width: width-paddingX*2,
            height: subtitleHeight
        ))
    }
}

public class ChartView: NSView {
    public var id: String = UUID().uuidString
    fileprivate let stateQueue: DispatchQueue

    fileprivate var animationEnabled: Bool = false
    fileprivate let animationDuration: CFTimeInterval = 0.25

    fileprivate init(frame: NSRect, queueLabel: String) {
        self.stateQueue = DispatchQueue(label: queueLabel, attributes: .concurrent)
        super.init(frame: frame)
        self.wantsLayer = true
        self.layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    fileprivate func read<T>(_ block: () -> T) -> T {
        self.stateQueue.sync(execute: block)
    }

    fileprivate func write(_ block: @escaping () -> Void) {
        self.stateQueue.async(flags: .barrier, execute: block)
    }

    fileprivate func displayIfVisible() {
        self.onMain { [weak self] in
            guard let self, self.window?.isVisible ?? false else { return }
            self.needsDisplay = true
        }
    }

    public func setAnimation(_ enabled: Bool) {
        self.write { self.animationEnabled = enabled }
    }

    fileprivate var animationsAllowed: Bool {
        self.read { self.animationEnabled } && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    fileprivate func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    fileprivate func fadeTransition() {
        let transition = CATransition()
        transition.type = .fade
        transition.duration = self.animationDuration
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        self.layer?.add(transition, forKey: kCATransition)
    }

    fileprivate func fadeOrDisplay() {
        self.onMain { [weak self] in
            guard let self, self.window?.isVisible ?? false else { return }
            if self.animationsAllowed {
                self.fadeTransition()
            }
            self.needsDisplay = true
        }
    }
}

public class LineChartView: ChartView {
    private final class PlotView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            (self.superview as? LineChartView)?.drawChart()
        }
    }

    private let plot = PlotView()
    private let minMaxLabel = NSTextField(labelWithString: "")

    private let dateFormatter = DateFormatter()

    private let history: LineChartData
    private var shadowPoints: [DoubleValue?] = []
    private var transparent: Bool = true
    private var gradientFill: Bool = true
    private var flipY: Bool = false
    private var minMax: Bool = false
    private var color: NSColor
    private var suffix: String
    private var toolTipFunc: ((DoubleValue) -> String)?
    private var isTooltipEnabled: Bool = true

    private var scale: Scale
    private var fixedScale: Double
    private var zeroValue: Double

    private var cursor: NSPoint? = nil
    private var stop: Bool = false
    private var lastSlideAt: CFTimeInterval = 0

    private var tooltipEnabledSnapshot: Bool {
        self.read { self.isTooltipEnabled }
    }

    public init(
        frame: NSRect = .zero,
        num: Int = 60,
        suffix: String = "%",
        color: NSColor = .controlAccentColor,
        scale: Scale = .none,
        fixedScale: Double = 1,
        zeroValue: Double = 0.01,
        animation: Bool = true,
        history: LineChartData? = nil
    ) {
        self.history = history ?? LineChartData(capacity: num)
        self.suffix = suffix
        self.color = color
        self.scale = scale
        self.fixedScale = fixedScale
        self.zeroValue = zeroValue

        super.init(frame: frame, queueLabel: "eu.exelban.Stats.Charts.Line")
        self.animationEnabled = animation

        self.plot.frame = self.bounds
        self.plot.autoresizingMask = [.width, .height]
        self.plot.wantsLayer = true
        self.addSubview(self.plot)

        self.minMaxLabel.font = NSFont.systemFont(ofSize: 9, weight: .light)
        self.minMaxLabel.isHidden = true
        self.addSubview(self.minMaxLabel)

        self.dateFormatter.dateFormat = "dd/MM HH:mm:ss"

        self.addTrackingArea(NSTrackingArea(
            rect: CGRect(x: 0, y: 0, width: self.frame.width, height: self.frame.height),
            options: [
                .activeAlways,
                .mouseEnteredAndExited,
                .mouseMoved,
                .inVisibleRect
            ],
            owner: self, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        self.plot.needsDisplay = true
    }

    internal func drawChart() {
        var originalPoints: [DoubleValue?] = []
        var shadowPoints: [DoubleValue?] = []
        var transparent: Bool = true
        var gradientFill: Bool = true
        var flipY: Bool = false
        var minMax: Bool = false
        var color: NSColor = .controlAccentColor
        var suffix: String = "%"
        var toolTipFunc: ((DoubleValue) -> String)?
        var isTooltipEnabled: Bool = true
        var scale: Scale = .none
        var fixedScale: Double = 1
        var zeroValue: Double = 0.01
        self.read {
            originalPoints = self.history.snapshot()
            shadowPoints = self.shadowPoints
            transparent = self.transparent
            gradientFill = self.gradientFill
            flipY = self.flipY
            minMax = self.minMax
            color = self.color
            suffix = self.suffix
            toolTipFunc = self.toolTipFunc
            isTooltipEnabled = self.isTooltipEnabled
            scale = self.scale
            fixedScale = self.fixedScale
            zeroValue = self.zeroValue
        }

        let points = self.stop ? shadowPoints : originalPoints
        guard let context = NSGraphicsContext.current?.cgContext, !points.isEmpty else { return }
        context.setShouldAntialias(true)
        var maxValue: Double = 0
        var minimum: Double = 0
        for case let point? in points {
            maxValue = max(maxValue, point.value)
            if scale == .linear { minimum = min(minimum, point.value) }
        }
        // Negative current and power readings extend the linear scale below zero.
        let extent = maxValue - minimum

        let lineColor: NSColor = color
        var gradientColor: NSColor = color.withAlphaComponent(0.5)
        if !transparent {
            gradientColor = color.withAlphaComponent(0.8)
        }
        if !gradientFill {
            gradientColor = color
        }
        let gradient = gradientFill ? NSGradient(colors: [
            gradientColor.withAlphaComponent(0.5),
            gradientColor.withAlphaComponent(1.0)
        ]) : nil

        let offset: CGFloat = 1 / (NSScreen.main?.backingScaleFactor ?? 1)
        let height: CGFloat = self.frame.height - offset
        let chartWidth: CGFloat = self.frame.width
        let xRatio: CGFloat = chartWidth / CGFloat(max(points.count - 1, 1))
        let zeroOffset = extent > 0 ? height * (-minimum / extent) : 0
        let zero = flipY ? height - zeroOffset : zeroOffset

        var lines: [[CGPoint]] = []
        var line: [CGPoint] = []
        var list: [(value: DoubleValue, point: CGPoint)] = []
        let needList = isTooltipEnabled && self.cursor != nil

        for (i, v) in points.enumerated() {
            guard let v else {
                if !line.isEmpty {
                    lines.append(line)
                    line = []
                }
                continue
            }

            var y = scaleValue(scale: scale, value: v.value - minimum, maxValue: extent,
                               zeroValue: zeroValue, maxHeight: height, limit: fixedScale)
            if flipY {
                y = height - y
            }

            let point = CGPoint(
                x: CGFloat(i) * xRatio,
                y: y
            )
            line.append(point)
            if needList {
                list.append((value: v, point: point))
            }
        }
        if !line.isEmpty {
            lines.append(line)
        }

        var path = NSBezierPath()
        for linePoints in lines {
            if linePoints.count == 1 {
                path = NSBezierPath(ovalIn: CGRect(x: linePoints[0].x-offset, y: linePoints[0].y-offset, width: 1, height: 1))
                lineColor.set()
                path.stroke()
                gradientColor.set()
                path.fill()
                continue
            }

            path = NSBezierPath()
            path.move(to: linePoints[0])
            for i in 1..<linePoints.count {
                path.line(to: linePoints[i])
            }
            lineColor.set()
            path.lineWidth = offset
            path.stroke()

            path = path.copy() as! NSBezierPath
            path.line(to: CGPoint(x: linePoints[linePoints.count-1].x, y: zero))
            path.line(to: CGPoint(x: linePoints[0].x, y: zero))
            path.close()
            if let gradient {
                gradient.draw(in: path, angle: 90)
            } else {
                gradientColor.set()
                path.fill()
            }
        }

        self.minMaxLabel.isHidden = !minMax || lines.isEmpty
        if !self.minMaxLabel.isHidden {
            self.minMaxLabel.stringValue = toolTipFunc?(DoubleValue(maxValue)) ?? "\(Int((maxValue * 100).rounded()))\(suffix)"
            self.minMaxLabel.textColor = self.isDarkMode ? .white : .textColor
            self.minMaxLabel.sizeToFit()
            let y = flipY ? 0 : height - self.minMaxLabel.frame.height
            self.minMaxLabel.setFrameOrigin(NSPoint(x: 0, y: y))
        }

        if isTooltipEnabled, let p = self.cursor, !list.isEmpty {
            let plotRect = CGRect(x: 0, y: 0, width: chartWidth, height: height)
            guard plotRect.contains(p) else { return }

            var over: (value: DoubleValue, point: CGPoint)?
            var overDist: CGFloat = .greatestFiniteMagnitude
            var under: (value: DoubleValue, point: CGPoint)?
            var underDist: CGFloat = .greatestFiniteMagnitude
            for item in list {
                let d = item.point.x - p.x
                if d >= 0, d < overDist { over = item; overDist = d }
                if d <= 0, -d < underDist { under = item; underDist = -d }
            }

            if let over, let under {
                let nearest = (overDist < underDist) ? over : under
                let vLine = NSBezierPath()
                vLine.move(to: CGPoint(x: nearest.point.x, y: 0))
                vLine.line(to: CGPoint(x: nearest.point.x, y: height))

                NSColor.tertiaryLabelColor.setStroke()
                vLine.lineWidth = offset
                vLine.stroke()

                let dotSize: CGFloat = 6
                let path = NSBezierPath(ovalIn: CGRect(
                    x: nearest.point.x-(dotSize/2),
                    y: nearest.point.y-(dotSize/2),
                    width: dotSize,
                    height: dotSize
                ))
                NSColor.windowBackgroundColor.setFill()
                path.fill()
                lineColor.setStroke()
                path.lineWidth = 2
                path.stroke()

                let date = self.dateFormatter.string(from: nearest.value.ts)
                let value = toolTipFunc?(nearest.value) ?? String(format: "%.0f", nearest.value.value * 100) + suffix
                drawToolTip(plotRect, nearest.point, value: value, subtitle: date)
            }
        }
    }

    public override func updateTrackingAreas() {
        self.trackingAreas.forEach({ self.removeTrackingArea($0) })
        if self.tooltipEnabledSnapshot {
            self.addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [
                    .activeAlways,
                    .mouseEnteredAndExited,
                    .mouseMoved,
                    .inVisibleRect
                ],
                owner: self, userInfo: nil
            ))
        }
        super.updateTrackingAreas()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard self.tooltipEnabledSnapshot else { return nil }
        return super.hitTest(point) == nil ? nil : self
    }

    public func addValue(_ value: DoubleValue) {
        self.history.append(value)
        self.historyUpdated()
    }

    private func slideTransition(_ dx: CGFloat, duration: CFTimeInterval) {
        guard dx != 0 else { return }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = dx
        animation.toValue = 0
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        self.plot.layer?.add(animation, forKey: "slide")
    }

    public func historyUpdated() {
        self.onMain { [weak self] in
            guard let self, self.window?.isVisible ?? false else { return }
            let count = self.history.capacity
            let dx = count > 1 ? self.bounds.width / CGFloat(count - 1) : 0
            guard dx >= 1, !self.stop, self.animationsAllowed else {
                self.plot.layer?.removeAnimation(forKey: "slide")
                self.lastSlideAt = 0
                self.needsDisplay = true
                return
            }
            let now = CACurrentMediaTime()
            let dt = self.lastSlideAt == 0 ? self.animationDuration : now - self.lastSlideAt
            self.lastSlideAt = now
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.slideTransition(dx, duration: min(max(dt, 0.1), 1.0))
            self.plot.display()
            CATransaction.commit()
        }
    }

    public func addValue(_ value: Double) {
        self.addValue(DoubleValue(value))
    }

    public func reinit(_ num: Int = 60) {
        self.history.resize(num)
        self.onMain { [weak self] in
            self?.plot.layer?.removeAnimation(forKey: "slide")
            self?.displayIfVisible()
        }
    }

    public func setScale(_ newScale: Scale, fixedScale: Double = 1) {
        guard self.read({ self.scale != newScale || self.fixedScale != fixedScale }) else { return }
        self.write {
            self.scale = newScale
            self.fixedScale = fixedScale
        }
        self.displayIfVisible()
    }

    public func setColor(_ newColor: NSColor) {
        guard self.read({ self.color }) != newColor else { return }
        self.write { self.color = newColor }
        self.displayIfVisible()
    }

    public func setGradientFill(_ newValue: Bool) {
        guard self.read({ self.gradientFill }) != newValue else { return }
        self.write { self.gradientFill = newValue }
        self.displayIfVisible()
    }

    public func setSuffix(_ newSuffix: String) {
        guard self.read({ self.suffix }) != newSuffix else { return }
        self.write { self.suffix = newSuffix }
        self.displayIfVisible()
    }

    public func setTransparent(_ newValue: Bool) {
        guard self.read({ self.transparent }) != newValue else { return }
        self.write { self.transparent = newValue }
        self.displayIfVisible()
    }

    public func setFlipY(_ newValue: Bool) {
        guard self.read({ self.flipY }) != newValue else { return }
        self.write { self.flipY = newValue }
        self.displayIfVisible()
    }

    public func setMinMax(_ newValue: Bool) {
        guard self.read({ self.minMax }) != newValue else { return }
        self.write { self.minMax = newValue }
        self.displayIfVisible()
    }

    public func setToolTipFunc(_ newValue: ((DoubleValue) -> String)?) {
        self.write { self.toolTipFunc = newValue }
    }

    public func setTooltipEnabled(_ newValue: Bool) {
        self.write { self.isTooltipEnabled = newValue }
        self.updateTrackingAreas()
    }

    public override func mouseEntered(with event: NSEvent) {
        guard self.tooltipEnabledSnapshot else { return }
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }

    public override func mouseMoved(with event: NSEvent) {
        guard self.tooltipEnabledSnapshot else { return }
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard self.tooltipEnabledSnapshot else { return }
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        guard self.tooltipEnabledSnapshot else { return }
        self.cursor = nil
        self.needsDisplay = true
    }

    public override func mouseDown(with: NSEvent) {
        guard self.tooltipEnabledSnapshot else { return }
        let points = self.history.snapshot()
        self.write { self.shadowPoints = points }
        self.stop = true
    }

    public override func mouseUp(with: NSEvent) {
        guard self.tooltipEnabledSnapshot else { return }
        self.stop = false
    }
}

public class NetworkChartView: ChartView {
    private var base: DataSizeBase = .byte
    private var speedUnit: String = NetworkSpeedUnitAuto

    private var reversedOrder: Bool

    private var inChart: LineChartView
    private var outChart: LineChartView

    public init(
        frame: NSRect = .zero,
        num: Int,
        minMax: Bool = true,
        reversedOrder: Bool = false,
        outColor: NSColor = .systemRed,
        inColor: NSColor = .systemBlue,
        scale: Scale = .none,
        fixedScale: Double = 1,
        animation: Bool = true,
        history: NetworkChartData? = nil
    ) {
        self.reversedOrder = reversedOrder

        let safeHeight = max(frame.height, 2)
        let topFrame = NSRect(x: frame.origin.x, y: safeHeight/2, width: frame.width, height: safeHeight/2)
        let bottomFrame = NSRect(x: frame.origin.x, y: 0, width: frame.width, height: safeHeight/2)
        let inFrame = self.reversedOrder ? topFrame : bottomFrame
        let outFrame = self.reversedOrder ? bottomFrame : topFrame
        self.inChart = LineChartView(frame: inFrame, num: num, color: inColor, scale: scale, fixedScale: fixedScale, zeroValue: 256.0, animation: animation, history: history?.input)
        self.outChart = LineChartView(frame: outFrame, num: num, color: outColor, scale: scale, fixedScale: fixedScale, zeroValue: 256.0, animation: animation, history: history?.output)

        super.init(frame: frame, queueLabel: "eu.exelban.Stats.Charts.Network")

        self.inChart.setMinMax(minMax)
        self.outChart.setMinMax(minMax)

        self.inChart.setFlipY(!self.reversedOrder)
        self.outChart.setFlipY(self.reversedOrder)

        let tooltip: (DoubleValue) -> String = { [weak self] v in
            let base: DataSizeBase = self?.read { self?.base ?? .byte } ?? .byte
            let speedUnit: String = self?.read { self?.speedUnit ?? NetworkSpeedUnitAuto } ?? NetworkSpeedUnitAuto
            return Units(bytes: Int64(v.value)).getReadableSpeed(base: base, unit: speedUnit)
        }
        self.inChart.setToolTipFunc(tooltip)
        self.outChart.setToolTipFunc(tooltip)

        self.addSubview(self.inChart)
        self.addSubview(self.outChart)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setBase(_ newBase: DataSizeBase) {
        self.write { self.base = newBase }
    }

    public func setSpeedUnit(_ newUnit: String) {
        self.write { self.speedUnit = newUnit }
    }

    public func addValue(upload: Double, download: Double, at date: Date = Date()) {
        self.inChart.addValue(DoubleValue(download, at: date))
        self.outChart.addValue(DoubleValue(upload, at: date))
    }

    public func historyUpdated() {
        self.inChart.historyUpdated()
        self.outChart.historyUpdated()
    }

    public func reinit(_ num: Int = 60) {
        self.inChart.reinit(num)
        self.outChart.reinit(num)
    }

    public func setScale(_ newScale: Scale, _ fixedScale: Double = 1) {
        self.inChart.setScale(newScale, fixedScale: fixedScale)
        self.outChart.setScale(newScale, fixedScale: fixedScale)
    }

    public override func setAnimation(_ enabled: Bool) {
        self.inChart.setAnimation(enabled)
        self.outChart.setAnimation(enabled)
    }

    public func setReverseOrder(_ newValue: Bool) {
        guard self.reversedOrder != newValue else { return }
        self.reversedOrder = newValue

        self.inChart.setFlipY(!self.reversedOrder)
        self.outChart.setFlipY(self.reversedOrder)

        let safeHeight = max(self.frame.height, 2)
        let topFrame = CGPoint(x: 0, y: safeHeight/2)
        let bottomFrame = CGPoint(x: 0, y: 0)
        self.inChart.setFrameOrigin(self.reversedOrder ? topFrame : bottomFrame)
        self.outChart.setFrameOrigin(self.reversedOrder ? bottomFrame : topFrame)

        self.inChart.display()
        self.outChart.display()
    }

    public func setColors(in inColor: NSColor? = nil, out outColor: NSColor? = nil) {
        if let inColor {
            self.inChart.setColor(inColor)
        }
        if let outColor {
            self.outChart.setColor(outColor)
        }
    }

    public func setTooltipState(_ newState: Bool) {
        self.inChart.setTooltipEnabled(newState)
        self.outChart.setTooltipEnabled(newState)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)

        let safeHeight = max(newSize.height, 2)
        let halfHeight = safeHeight/2
        let topFrame = NSRect(x: 0, y: halfHeight, width: newSize.width, height: halfHeight)
        let bottomFrame = NSRect(x: 0, y: 0, width: newSize.width, height: halfHeight)

        self.inChart.frame = self.reversedOrder ? topFrame : bottomFrame
        self.outChart.frame = self.reversedOrder ? bottomFrame : topFrame
    }
}

public class PieChartView: ChartView {
    private var filled: Bool
    private var drawValue: Bool
    private var lineCap: CGLineCap
    private let lineWidth: CGFloat
    private var segments: [PopupColorValue]

    private var nonActiveSegmentColor: NSColor = NSColor.lightGray
    private var value: Double? = nil
    private var maxValue: Double = 1
    private var text: String? = nil
    private var color: NSColor = NSColor.systemBlue

    public init(
        frame: NSRect = .zero,
        segments: [PopupColorValue] = [],
        filled: Bool = false,
        drawValue: Bool = false,
        animation: Bool = true,
        lineCap: CGLineCap = .round,
        lineWidth: CGFloat = 7
    ) {
        self.filled = filled
        self.drawValue = drawValue
        self.segments = segments
        self.lineCap = lineCap
        self.lineWidth = lineWidth

        super.init(frame: frame, queueLabel: "eu.exelban.Stats.Charts.Pie")
        self.animationEnabled = animation

        self.setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ rect: CGRect) {
        var filled: Bool = false
        var drawValue: Bool = false
        var nonActiveSegmentColor: NSColor = NSColor.lightGray
        var value: Double? = nil
        var text: String? = nil
        var segments: [PopupColorValue] = []
        var color: NSColor = NSColor.systemBlue
        var lineCap: CGLineCap = .butt
        self.read {
            filled = self.filled
            drawValue = self.drawValue
            nonActiveSegmentColor = self.nonActiveSegmentColor
            value = self.value
            text = self.text
            segments = self.segments
            color = self.color
            lineCap = self.lineCap
        }

        let maxWidth = min(self.frame.width, self.frame.height) / 2
        let arcWidth = filled ? maxWidth : min(max(self.lineWidth, 0), maxWidth)
        let fullCircle: CGFloat = 2 * CGFloat.pi
        if segments.isEmpty {
            segments = [PopupColorValue(value ?? 0, color: color)]
        }

        let totalAmount = segments.reduce(0) { $0 + $1.value }
        if totalAmount < 1 {
            segments.append(PopupColorValue(Double(1-totalAmount), color: nonActiveSegmentColor.withAlphaComponent(0.5)))
        }

        let centerPoint = CGPoint(x: self.frame.width/2, y: self.frame.height/2)
        let radius = (min(self.frame.width, self.frame.height) - arcWidth) / 2

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setShouldAntialias(true)

        context.setLineWidth(arcWidth)
        context.setLineCap(lineCap)

        let startAngle: CGFloat = CGFloat.pi/2
        var previousAngle = startAngle

        for segment in segments.reversed() {
            let currentAngle: CGFloat = previousAngle + (CGFloat(segment.value) * fullCircle)

            if let color = segment.color {
                context.setStrokeColor(color.cgColor)
            }
            context.addArc(center: centerPoint, radius: radius, startAngle: previousAngle, endAngle: currentAngle, clockwise: false)
            context.strokePath()

            previousAngle = currentAngle
        }

        if let text = text {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let stringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 10, weight: .regular),
                NSAttributedString.Key.foregroundColor: self.isDarkMode ? NSColor.white : NSColor.textColor,
                NSAttributedString.Key.paragraphStyle: style
            ]

            let width: CGFloat = text.widthOfString(usingFont: NSFont.systemFont(ofSize: 10))
            let rect = CGRect(x: ((self.frame.width-width)/2)-0.5, y: (self.frame.height-6)/2, width: width, height: 13)
            let str = NSAttributedString.init(string: text, attributes: stringAttributes)
            str.draw(with: rect)
        } else if let value = value, drawValue {
            let diameter = min(self.bounds.width, self.bounds.height)
            let fontSize = diameter > 60 ? min(18, 15 + (diameter - 60) / 12) : 15 * pow(diameter / 60, 1.7)
            let font = NSFont.systemFont(ofSize: fontSize, weight: diameter >= 80 ? .medium : .regular)
            let stringAttributes = [
                NSAttributedString.Key.font: font,
                NSAttributedString.Key.foregroundColor: self.isDarkMode ? NSColor.white : NSColor.textColor,
                NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
            ]

            let percentage = "\(Int((value * 100).rounded()))%"
            let str = NSAttributedString.init(string: percentage, attributes: stringAttributes)
            let size = str.size()
            str.draw(at: CGPoint(x: centerPoint.x - size.width/2, y: centerPoint.y - size.height/2))
        }
    }

    public func setValue(_ value: Double, segments: [PopupColorValue]? = nil, nonActiveSegmentColor: NSColor? = nil) {
        let sanitized = value.isFinite ? value : 0
        self.write {
            if let segments { self.segments = segments }
            if let nonActiveSegmentColor { self.nonActiveSegmentColor = nonActiveSegmentColor }
            if sanitized > 1 {
                if sanitized > self.maxValue {
                    self.maxValue = sanitized
                }
                self.value = sanitized / self.maxValue
            } else {
                self.value = sanitized
            }
        }
        self.fadeOrDisplay()
    }

    public func setText(_ value: String?) {
        self.write { self.text = value }
        self.displayIfVisible()
    }

    public func setSegments(_ segments: [PopupColorValue]) {
        self.write { self.segments = segments }
        self.fadeOrDisplay()
    }

    public func setNonActiveSegmentColor(_ newColor: NSColor) {
        self.write {
            guard self.nonActiveSegmentColor != newColor else { return }
            self.nonActiveSegmentColor = newColor
        }
        self.displayIfVisible()
    }
}

public class ColumnChartView: ChartView {
    private var values: [PopupColorValue] = []
    private var cursor: CGPoint? = nil

    public init(frame: NSRect = NSRect.zero, num: Int, animation: Bool = true) {
        super.init(frame: frame, queueLabel: "eu.exelban.Stats.Charts.Column")
        self.animationEnabled = animation
        self.values = Array(repeating: PopupColorValue(0, color: .controlAccentColor), count: num)

        self.addTrackingArea(NSTrackingArea(
            rect: CGRect(x: 0, y: 0, width: self.frame.width, height: self.frame.height),
            options: [
                .activeAlways,
                .mouseEnteredAndExited,
                .mouseMoved,
                .inVisibleRect
            ],
            owner: self, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        var values: [PopupColorValue] = []
        self.read {
            values = self.values
        }

        guard !values.isEmpty else { return }

        let spacing: CGFloat = 2
        let count: CGFloat = CGFloat(values.count)
        guard count > 0, self.frame.width > 0, self.frame.height > 0 else { return }

        let partitionSize: CGSize = CGSize(width: (self.frame.width - (count*spacing)) / count, height: self.frame.height)
        let radius: CGFloat = min(3, partitionSize.width/2)

        var list: [(value: Double, path: NSBezierPath)] = []
        var x: CGFloat = 0
        for i in 0..<values.count {
            let track = NSBezierPath(
                roundedRect: NSRect(x: x, y: 0, width: partitionSize.width, height: partitionSize.height),
                xRadius: radius, yRadius: radius
            )
            NSColor.underPageBackgroundColor.withAlphaComponent(0.75).setFill()
            track.fill()
            track.close()

            let value = values[i]
            let color = value.color ?? .controlAccentColor
            let h = min(max(0, CGFloat(value.value) * partitionSize.height), partitionSize.height)

            if h > 0 {
                let fill = NSBezierPath(
                    roundedRect: NSRect(x: x, y: 0, width: partitionSize.width, height: h),
                    xRadius: radius, yRadius: radius
                )
                if let gradient = NSGradient(colors: [
                    color.withAlphaComponent(0.5),
                    color.withAlphaComponent(1.0)
                ]) {
                    gradient.draw(in: fill, angle: 90)
                } else {
                    color.setFill()
                    fill.fill()
                }
                fill.close()
            }

            x += partitionSize.width + spacing
            list.append((value: value.value, path: track))
        }

        if let p = self.cursor {
            let matchingBlock = list.first(where: { $0.path.contains(p) })
            if let block = matchingBlock {
                let value = "\(Int((block.value * 100).rounded()))%"
                drawToolTip(self.bounds, p, value: value)
            }
        }
    }

    public func setValues(_ values: [PopupColorValue]) {
        self.write { self.values = values }
        self.fadeOrDisplay()
    }

    public override func mouseEntered(with event: NSEvent) {
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }
    public override func mouseMoved(with event: NSEvent) {
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }
    public override func mouseDragged(with event: NSEvent) {
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }
    public override func mouseExited(with event: NSEvent) {
        self.cursor = nil
        self.needsDisplay = true
    }

    public override func updateTrackingAreas() {
        self.trackingAreas.forEach({ self.removeTrackingArea($0) })
        self.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [
                .activeAlways,
                .mouseEnteredAndExited,
                .mouseMoved,
                .inVisibleRect
            ],
            owner: self, userInfo: nil
        ))
        super.updateTrackingAreas()
    }
}

public class GridChartView: ChartView {
    private let okColor: NSColor = .systemGreen
    private let notOkColor: NSColor = .systemRed
    private let inactiveColor: NSColor = .underPageBackgroundColor.withAlphaComponent(0.4)

    private let history: GridChartData
    private let grid: (rows: Int, columns: Int)

    private let dateFormatter = DateFormatter()
    private var cursor: NSPoint? = nil

    public init(frame: NSRect = .zero, grid: (rows: Int, columns: Int), history: GridChartData? = nil) {
        self.history = history ?? GridChartData(capacity: grid.rows * grid.columns)
        self.grid = grid
        super.init(frame: frame, queueLabel: "eu.exelban.Stats.Charts.Grid")

        self.dateFormatter.dateFormat = "HH:mm:ss"

        self.addTrackingArea(NSTrackingArea(
            rect: CGRect(x: 0, y: 0, width: self.frame.width, height: self.frame.height),
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        var grid: (rows: Int, columns: Int) = (0, 0)
        var values: [DoubleValue?] = []
        self.read {
            grid = self.grid
            values = self.history.snapshot()
        }

        let spacing: CGFloat = 2
        let size: CGSize = CGSize(
            width: (self.frame.width - ((CGFloat(grid.rows)-1) * spacing)) / CGFloat(grid.rows),
            height: (self.frame.height - ((CGFloat(grid.columns)-1) * spacing)) / CGFloat(grid.columns)
        )
        var origin: CGPoint = CGPoint(x: 0, y: (size.height + spacing) * CGFloat(grid.columns - 1))

        let cursor = self.cursor
        var hovered: DoubleValue? = nil

        var i: Int = 0
        for _ in 0..<grid.columns {
            for _ in 0..<grid.rows {
                let rect = NSRect(origin: origin, size: size)
                let box = NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1)
                (values[i].map { $0.value > 0 ? self.okColor : self.notOkColor } ?? self.inactiveColor).setFill()
                box.fill()
                box.close()
                if let c = cursor, rect.contains(c), let v = values[i] {
                    hovered = v
                }
                i += 1
                origin.x += size.width + spacing
            }
            origin.x = 0
            origin.y -= size.height + spacing
        }

        if let v = hovered, let c = cursor {
            let text = self.dateFormatter.string(from: v.ts)
            drawToolTip(self.bounds, c, value: text)
        }
    }

    public func historyUpdated() {
        self.displayIfVisible()
    }

    public func addValue(_ value: Bool, at date: Date = Date()) {
        self.history.append(value, at: date)
        self.displayIfVisible()
    }

    public override func mouseEntered(with event: NSEvent) {
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }

    public override func mouseMoved(with event: NSEvent) {
        self.cursor = self.convert(event.locationInWindow, from: nil)
        self.needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        self.cursor = nil
        self.needsDisplay = true
    }

    public override func updateTrackingAreas() {
        self.trackingAreas.forEach({ self.removeTrackingArea($0) })
        self.addTrackingArea(NSTrackingArea(
            rect: CGRect(x: 0, y: 0, width: self.frame.width, height: self.frame.height),
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self, userInfo: nil
        ))
        super.updateTrackingAreas()
    }
}

public class BarChartView: ChartView {
    private var values: [PopupColorValue] = []

    private var size: CGFloat?
    private var horizontal: Bool

    public init(frame: NSRect = NSRect.zero, size: CGFloat? = nil, horizontal: Bool = false, animation: Bool = true) {
        self.size = size
        self.horizontal = horizontal

        super.init(frame: frame, queueLabel: "eu.exelban.Stats.Charts.Bar")
        self.animationEnabled = animation
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        var widthHeight: CGFloat? = nil
        var isHorizontal: Bool = false
        var values: [PopupColorValue] = []
        self.read {
            widthHeight = self.size
            isHorizontal = self.horizontal
            values = self.values
        }

        let totalValue = values.reduce(0) { $0 + $1.value }
        if totalValue < 1 {
            values.append(PopupColorValue(1 - totalValue, color: NSColor.lightGray.withAlphaComponent(0.25)))
        }

        let barSize = widthHeight ?? (isHorizontal ? self.frame.height : self.frame.width)
        let adjustedTotal = values.reduce(0) { $0 + $1.value }
        guard adjustedTotal > 0 else { return }

        guard let context = NSGraphicsContext.current?.cgContext else { return }

        let barRect: NSRect = isHorizontal
            ? NSRect(x: 0, y: (self.frame.height - barSize) / 2, width: self.frame.width, height: barSize)
            : NSRect(x: (self.frame.width - barSize) / 2, y: 0, width: barSize, height: self.frame.height)
        let clipPath = NSBezierPath(roundedRect: barRect, xRadius: 3, yRadius: 3)

        context.saveGState()
        clipPath.addClip()

        var offset: CGFloat = 0

        for value in values {
            let color = value.color ?? .controlAccentColor
            let segmentLength = CGFloat(value.value / adjustedTotal) * (isHorizontal ? self.frame.width : self.frame.height)

            let rect: NSRect = isHorizontal
                ? NSRect(x: offset, y: (self.frame.height - barSize) / 2, width: segmentLength, height: barSize)
                : NSRect(x: (self.frame.width - barSize) / 2, y: offset, width: barSize, height: segmentLength)

            let path = NSBezierPath(rect: rect)
            color.setFill()
            path.fill()

            offset += segmentLength
        }

        context.restoreGState()
    }

    public func setValue(_ values: PopupColorValue) {
        self.write { self.values = [values] }
        self.fadeOrDisplay()
    }

    public func setValues(_ values: [PopupColorValue]) {
        self.write { self.values = values }
        self.fadeOrDisplay()
    }
}
