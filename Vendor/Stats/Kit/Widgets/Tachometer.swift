//
//  Tachometer.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 11/10/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class Tachometer: WidgetWrapper {
    private var labelState: Bool = false
    private var monochromeState: Bool = false

    private let labelView: Label
    private var segments: [ColorValue] = []

    public init(title: String) {
        self.labelView = Label(title: title, config: [:])
        self.labelState = Store.shared.bool(key: "\(title)_tachometer_label", defaultValue: false)
        self.monochromeState = Store.shared.bool(key: "\(title)_tachometer_monochrome", defaultValue: false)

        super.init(.tachometer, title: title, frame: NSRect(
            x: 0, y: Constants.Widget.margin.y,
            width: Constants.Widget.chartHeight, height: Constants.Widget.chartHeight
        ))
        self.addSubview(self.labelView)
        self.labelView.setFrameOrigin(.zero)
        self.updateLabel()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var offset: CGFloat {
        self.labelState ? self.labelView.frame.width + Constants.Widget.spacing : 0
    }

    private func updateLabel() {
        self.labelView.isHidden = !self.labelState
        self.shadowSize.width = self.bounds.height + self.offset
        self.setFrameSize(self.shadowSize)
        self.widthHandler?()
        self.needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var parts = self.queue.sync { self.segments }
        let radius = self.bounds.height / 2
        let center = CGPoint(x: self.offset + radius, y: radius / 2)
        guard !parts.isEmpty else {
            let dash = NSAttributedString(string: "—", attributes: [.foregroundColor: NSColor.textColor])
            dash.draw(at: NSPoint(x: center.x - dash.size().width / 2, y: radius - dash.size().height / 2))
            return
        }

        // The unused portion stays grey, including when GPU utilization is zero.
        parts.append(ColorValue(1, color: NSColor.lightGray.withAlphaComponent(0.5)))
        context.setShouldAntialias(true)
        context.setLineWidth(radius)
        context.setLineCap(.butt)
        var start = CGFloat.pi
        for part in parts where part.value.isFinite && part.value > 0 {
            let end = max(0, start - CGFloat(part.value) * .pi)
            let color = part.color ?? NSColor.systemBlue
            context.setStrokeColor((self.monochromeState ? color.grayscaled() : color).cgColor)
            context.addArc(center: center, radius: radius / 2, startAngle: start, endAngle: end, clockwise: true)
            context.strokePath()
            start = end
            if start == 0 { break }
        }
    }

    public func setValue(_ list: [ColorValue]) {
        self.queue.sync { self.segments = list }
        self.redraw()
    }

    // MARK: - Settings

    public override func settings() -> NSView {
        let view = SettingsContainerView()

        view.addArrangedSubview(PreferencesSection(group: "Tachometer widget", [
            PreferencesRow(localizedString("Show vertical label"), component: self.switchView(
                action: #selector(self.toggleLabel),
                state: self.labelState
            )),
            PreferencesRow(localizedString("Monochrome accent"), component: self.switchView(
                action: #selector(self.toggleMonochrome),
                state: self.monochromeState
            ))
        ]))

        return view
    }

    @objc private func toggleLabel(_ sender: NSControl) {
        self.labelState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_label", value: self.labelState)

        self.updateLabel()
    }

    @objc private func toggleMonochrome(_ sender: NSControl) {
        self.monochromeState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_monochrome", value: self.monochromeState)
        self.redraw()
    }
}
