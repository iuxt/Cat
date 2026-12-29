//
//  NetworkChart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 19/01/2021.
//  Using Swift 5.0.
//  Running on macOS 11.1.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class NetworkChart: BitmapWidget {
    private var boxState: Bool = false
    private var frameState: Bool = false
    private var labelState: Bool = false
    private var gradientFillState: Bool = true
    private var historyCount: Int = 60
    private var downloadColor: SColor = .secondBlue
    private var uploadColor: SColor = .secondRed
    private var scaleState: Scale = .linear
    private var reverseOrderState: Bool = false

    private var points: [(Double?, Double?)] = []

    private var width: CGFloat {
        get {
            switch self.historyCount {
            case 30:
                return 22
            case 60:
                return 30
            case 90:
                return 40
            case 120:
                return 50
            default:
                return 30
            }
        }
    }

    private var historyNumbers: [KeyValue_p] = [
        KeyValue_t(key: "30", value: "30"),
        KeyValue_t(key: "60", value: "60"),
        KeyValue_t(key: "90", value: "90"),
        KeyValue_t(key: "120", value: "120")
    ]
    private var colors: [SColor] = SColor.allCases

    private var boxSettingsView: NSSwitch? = nil
    private var frameSettingsView: NSSwitch? = nil

    public var NSLabelCharts: [NSAttributedString] = []

    public init(title: String, config: NSDictionary) {
        var widgetTitle: String = title
        if let titleFromConfig = config["Title"] as? String {
            widgetTitle = titleFromConfig
        }
        if let unsupportedColors = config["Unsupported colors"] as? [String] {
            self.colors = self.colors.filter{ !unsupportedColors.contains($0.key) }
        }

        super.init(.networkChart, title: widgetTitle, frame: CGRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: 30 + (2*Constants.Widget.margin.x),
            height: Constants.Widget.chartHeight
        ))

        self.labelState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_label", defaultValue: self.labelState)
        self.boxState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_box", defaultValue: self.boxState)
        self.frameState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_frame", defaultValue: self.title == "SSD")
        self.gradientFillState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_gradientFill", defaultValue: self.gradientFillState)
        let savedCount = Store.shared.int(key: "\(self.title)_\(self.type.rawValue)_historyCount", defaultValue: self.historyCount)
        if [30, 60, 90, 120].contains(savedCount) { self.historyCount = savedCount }
        self.downloadColor = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_downloadColor", defaultValue: self.downloadColor.key))
        self.uploadColor = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_uploadColor", defaultValue: self.uploadColor.key))
        self.scaleState = Scale.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_scale", defaultValue: self.scaleState.key))
        self.reverseOrderState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_reverseOrder", defaultValue: self.reverseOrderState)

        self.points = Array(repeating: (nil, nil), count: self.historyCount)

        self.updateWidgetSize()

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let stringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 7, weight: .regular),
            NSAttributedString.Key.foregroundColor: NSColor.textColor,
            NSAttributedString.Key.paragraphStyle: style
        ]

        for char in String(self.title.prefix(3)).uppercased().reversed() {
            let str = NSAttributedString.init(string: "\(char)", attributes: stringAttributes)
            self.NSLabelCharts.append(str)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawWidget() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        var points: [(Double?, Double?)] = []
        var labelState: Bool = false
        var gradientFillState: Bool = true
        var boxState: Bool = false
        var frameState: Bool = false
        var scaleState: Scale = .linear
        var reverseOrderState: Bool = false
        var originWidth: CGFloat = 0
        var labelString: [NSAttributedString] = []
        var downloadColor: SColor = .secondBlue
        var uploadColor: SColor = .secondRed
        self.queue.sync {
            points = self.points
            labelState = self.labelState
            gradientFillState = self.gradientFillState
            boxState = self.boxState
            frameState = self.frameState
            scaleState = self.scaleState
            reverseOrderState = self.reverseOrderState
            labelString = self.NSLabelCharts
            originWidth = self.width
            downloadColor = self.downloadColor
            uploadColor = self.uploadColor
        }

        let lineWidth = self.pixelWidth
        let offset = lineWidth / 2
        let boxSize: CGSize = CGSize(width: originWidth - (Constants.Widget.margin.x*2), height: self.frame.size.height)
        var x: CGFloat = 0
        var width = originWidth + (Constants.Widget.margin.x*2)

        if labelState {
            let letterHeight = self.frame.height / 3
            let letterWidth: CGFloat = 6.0

            var yMargin: CGFloat = 0
            for char in labelString {
                let rect = CGRect(x: x, y: yMargin, width: letterWidth, height: letterHeight)
                char.draw(with: rect)
                yMargin += letterHeight
            }

            width += letterWidth + Constants.Widget.spacing
            x = letterWidth + Constants.Widget.spacing
        }

        let box = NSBezierPath(roundedRect: NSRect(
            x: x + offset,
            y: offset,
            width: originWidth - offset*2,
            height: boxSize.height - (offset*2)
        ), xRadius: 2, yRadius: 2)

        if boxState {
            (self.isDarkMode ? NSColor.white : NSColor.black).set()
            box.stroke()
            box.fill()
        }

        let chartFrame = NSRect(
            x: x+offset+lineWidth,
            y: offset,
            width: box.bounds.width - (offset*2+lineWidth),
            height: box.bounds.height - offset
        )
        let zero = chartFrame.midY
        let xRatio = (chartFrame.width + lineWidth * 3) / CGFloat(points.count)

        func drawSeries(_ values: [Double?], color: SColor, upper: Bool) {
            guard let color = color.additional as? NSColor,
                  let maximum = values.compactMap({ $0 }).max() else { return }
            let gradient = gradientFillState ? NSGradient(colors: [color.withAlphaComponent(0.5), color]) : nil
            let path = NSBezierPath()
            path.lineWidth = lineWidth

            // Close each run separately so a missing counter leaves a gap.
            var start: CGFloat?
            func finish() {
                guard let first = start else { return }
                defer {
                    path.removeAllPoints()
                    start = nil
                }
                if path.elementCount == 1 {
                    let point = path.currentPoint
                    color.setFill()
                    NSBezierPath(ovalIn: CGRect(x: point.x - offset, y: point.y - offset,
                                                width: lineWidth, height: lineWidth)).fill()
                    return
                }
                color.setStroke()
                path.stroke()
                path.line(to: CGPoint(x: path.currentPoint.x, y: zero))
                path.line(to: CGPoint(x: first, y: zero))
                path.close()
                guard !path.bounds.isEmpty else { return }
                if let gradient {
                    gradient.draw(in: path, angle: upper ? 90 : 270)
                } else {
                    color.setFill()
                    path.fill()
                }
            }

            for (index, value) in values.enumerated() {
                guard let value else { finish(); continue }
                let x = CGFloat(index) * xRatio + chartFrame.origin.x - lineWidth
                let height = scaleValue(scale: scaleState, value: value, maxValue: max(1, maximum),
                                        zeroValue: 256, maxHeight: chartFrame.height / 2, limit: 1)
                let point = CGPoint(x: x, y: zero + (upper ? height : -height))
                if start == nil {
                    start = x
                    path.move(to: point)
                } else {
                    path.line(to: point)
                }
            }
            finish()
        }

        context.saveGState()
        drawSeries(points.map { $0.0 }, color: uploadColor, upper: !reverseOrderState)
        drawSeries(points.map { $0.1 }, color: downloadColor, upper: reverseOrderState)
        context.restoreGState()

        if boxState || frameState {
            (self.isDarkMode ? NSColor.white : NSColor.black).set()
            box.lineWidth = lineWidth
            box.stroke()
        }

        self.setWidth(width)
    }

    public func setValue(upload: Double?, download: Double?) {
        let changed = self.queue.sync { () -> Bool in
            // A repeated sample only stops moving the graph once the entire
            // visible history matches, including gaps in either direction.
            guard self.points.contains(where: { $0.0 != upload || $0.1 != download }) else { return false }
            self.points.remove(at: 0)
            self.points.append((upload, download))
            return true
        }
        if changed { self.redraw() }
    }

    // MARK: - Settings

    public override func settings() -> NSView {
        let view = SettingsContainerView()

        let box = self.switchView(
            action: #selector(self.toggleBox),
            state: self.boxState
        )
        self.boxSettingsView = box
        let frame = self.switchView(
            action: #selector(self.toggleFrame),
            state: self.frameState
        )
        self.frameSettingsView = frame

        view.addArrangedSubview(PreferencesSection(group: "Read/write chart", [
            PreferencesRow(localizedString("Show vertical label"), component: self.switchView(
                action: #selector(self.toggleLabel),
                state: self.labelState
            )),
            PreferencesRow(localizedString("Show background"), component: box),
            PreferencesRow(localizedString("Show border"), component: frame),
            PreferencesRow(localizedString("Swap reads and writes"), component: self.switchView(
                action: #selector(self.toggleReverseOrder),
                state: self.reverseOrderState
            )),
            PreferencesRow(localizedString("Read color"), component: self.colorSelectView(
                action: #selector(self.toggleDownloadColor),
                items: self.colors,
                selected: self.downloadColor.key
            )),
            PreferencesRow(localizedString("Write color"), component: self.colorSelectView(
                action: #selector(self.toggleUploadColor),
                items: self.colors,
                selected: self.uploadColor.key
            )),
            PreferencesRow(localizedString("Gradient fill"), component: self.switchView(
                action: #selector(self.toggleGradientFill),
                state: self.gradientFillState
            ))
        ]))

        view.addArrangedSubview(PreferencesSection(group: "Chart range", [
            PreferencesRow(localizedString("Sample count"), component: self.selectView(
                action: #selector(self.toggleHistoryCount),
                items: self.historyNumbers,
                selected: "\(self.historyCount)"
            )),
            PreferencesRow(localizedString("Scaling"), component: self.selectView(
                action: #selector(self.toggleScale),
                items: Scale.allCases.filter({ $0 != .fixed }),
                selected: self.scaleState.key
            ))
        ]))

        return view
    }

    @objc private func toggleLabel(_ sender: NSControl) {
        self.labelState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_label", value: self.labelState)
        self.updateWidgetSize()
    }

    private func updateWidgetSize() {
        let width = self.width + (2 * Constants.Widget.margin.x) + (self.labelState ? 6 + Constants.Widget.spacing : 0)
        self.shadowSize.width = width
        self.setFrameSize(self.shadowSize)
        self.widthHandler?()
        self.invalidateImage()
    }

    @objc private func toggleBox(_ sender: NSControl) {
        let state = controlState(sender)
        self.queue.sync {
            self.boxState = state
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_box", value: self.boxState)

        if self.frameState {
            self.frameSettingsView?.state = .off
            self.queue.sync {
                self.frameState = false
            }
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_frame", value: self.frameState)
        }

        self.invalidateImage()
    }

    @objc private func toggleFrame(_ sender: NSControl) {
        let state = controlState(sender)
        self.queue.sync {
            self.frameState = state
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_frame", value: self.frameState)

        if self.boxState {
            self.boxSettingsView?.state = .off
            self.queue.sync {
                self.boxState = false
            }
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_box", value: self.boxState)
        }

        self.invalidateImage()
    }

    @objc private func toggleHistoryCount(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let num = Int(key) else { return }
        self.queue.sync {
            self.historyCount = num

            if num < self.points.count {
                self.points = Array(self.points.suffix(num))
            } else if num > self.points.count {
                self.points = Array(repeating: (nil, nil), count: num - self.points.count) + self.points
            }
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_historyCount", value: self.historyCount)

        self.updateWidgetSize()
    }

    @objc private func toggleDownloadColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.queue.sync {
            self.downloadColor = SColor.fromString(key, defaultValue: self.downloadColor)
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_downloadColor", value: self.downloadColor.key)
        self.invalidateImage()
    }

    @objc private func toggleUploadColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.queue.sync {
            self.uploadColor = SColor.fromString(key, defaultValue: self.uploadColor)
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_uploadColor", value: self.uploadColor.key)
        self.invalidateImage()
    }

    @objc private func toggleGradientFill(_ sender: NSControl) {
        let state = controlState(sender)
        self.queue.sync {
            self.gradientFillState = state
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_gradientFill", value: self.gradientFillState)
        self.invalidateImage()
    }

    @objc private func toggleScale(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String,
              let value = Scale.allCases.first(where: { $0.key == key }) else { return }
        self.queue.sync {
            self.scaleState = value
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_scale", value: key)
        self.invalidateImage()
    }

    @objc private func toggleReverseOrder(_ sender: NSControl) {
        let state = controlState(sender)
        self.queue.sync {
            self.reverseOrderState = state
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_reverseOrder", value: self.reverseOrderState)
        self.invalidateImage()
    }
}
