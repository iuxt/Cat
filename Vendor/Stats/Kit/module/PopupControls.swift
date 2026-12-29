//
//  PopupControls.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 29/09/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//
// swiftlint:disable file_length

import AppKit

public extension String {
    func widthOfString(usingFont font: NSFont) -> CGFloat {
        let fontAttributes = [NSAttributedString.Key.font: font]
        let size = self.size(withAttributes: fontAttributes)
        return size.width
    }
}

public extension NSView {
    var isDarkMode: Bool {
        switch self.effectiveAppearance.name {
        case .darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastVibrantDark:
            return true
        default:
            return false
        }
    }
}

public class NSButtonWithPadding: NSButton {
    public var horizontalPadding: CGFloat = 0
    public var verticalPadding: CGFloat = 0

    public override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width += self.horizontalPadding
        size.height += self.verticalPadding
        return size
    }
}

public class TextView: NSTextField {
    public override init(frame: NSRect = .zero) {
        super.init(frame: frame)

        self.isEditable = false
        self.isSelectable = false
        self.isBezeled = false
        self.wantsLayer = true
        self.textColor = .labelColor
        self.backgroundColor = .clear
        self.canDrawSubviewsIntoLayer = true
        self.alignment = .natural
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class LabelField: NSTextField {
    public init(frame: NSRect = NSRect.zero, _ label: String = "", size: CGFloat = 12) {
        super.init(frame: frame)

        self.isEditable = false
        self.isSelectable = false
        self.isBezeled = false
        self.wantsLayer = true
        self.backgroundColor = .clear
        self.canDrawSubviewsIntoLayer = true

        self.stringValue = label
        self.textColor = .secondaryLabelColor
        self.alignment = .natural
        self.font = NSFont.systemFont(ofSize: size, weight: .regular)

        self.cell?.truncatesLastVisibleLine = true
        self.cell?.usesSingleLineMode = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class ValueField: NSTextField {
    public init(frame: NSRect = NSRect.zero, _ value: String = "", size: CGFloat = 13) {
        super.init(frame: frame)

        self.isEditable = false
        self.isSelectable = false
        self.isBezeled = false
        self.wantsLayer = true
        self.backgroundColor = .clear
        self.canDrawSubviewsIntoLayer = true

        self.stringValue = value
        self.textColor = .textColor
        self.alignment = .trailing
        self.font = NSFont.systemFont(ofSize: size, weight: .medium)

        self.cell?.usesSingleLineMode = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public var isRTL: Bool {
    NSApp.userInterfaceLayoutDirection == .rightToLeft
}

public extension NSTextAlignment {
    static var trailing: NSTextAlignment {
        isRTL ? .left : .right
    }
}

public extension NSBezierPath {
    func addArrow(start: CGPoint, end: CGPoint, pointerLineLength: CGFloat, arrowAngle: CGFloat) {
        self.move(to: start)
        self.line(to: end)

        let startEndAngle = atan((end.y - start.y) / (end.x - start.x)) + ((end.x - start.x) < 0 ? CGFloat(Double.pi) : 0)
        let arrowLine1 = CGPoint(
            x: end.x + pointerLineLength * cos(CGFloat(Double.pi) - startEndAngle + arrowAngle),
            y: end.y - pointerLineLength * sin(CGFloat(Double.pi) - startEndAngle + arrowAngle)
        )
        let arrowLine2 = CGPoint(
            x: end.x + pointerLineLength * cos(CGFloat(Double.pi) - startEndAngle - arrowAngle),
            y: end.y - pointerLineLength * sin(CGFloat(Double.pi) - startEndAngle - arrowAngle)
        )

        self.line(to: arrowLine1)
        self.move(to: end)
        self.line(to: arrowLine2)
    }
}

public func separatorView(_ title: String, origin: NSPoint = NSPoint(x: 0, y: 0), width: CGFloat = 0, rightInset: CGFloat = 0) -> NSView {
    let view: NSView = NSView(frame: NSRect(x: origin.x, y: origin.y, width: width, height: 30))
    view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true

    let labelView = NSTextField(labelWithString: title)
    labelView.translatesAutoresizingMaskIntoConstraints = false
    labelView.alignment = .center
    labelView.font = .systemFont(ofSize: 11)
    labelView.textColor = .secondaryLabelColor
    labelView.alphaValue = 0.65
    labelView.setContentHuggingPriority(.required, for: .horizontal)
    labelView.setContentCompressionResistancePriority(.required, for: .horizontal)

    let leftLine = NSBox()
    leftLine.translatesAutoresizingMaskIntoConstraints = false
    leftLine.boxType = .separator

    let rightLine = NSBox()
    rightLine.translatesAutoresizingMaskIntoConstraints = false
    rightLine.boxType = .separator

    view.addSubview(leftLine)
    view.addSubview(labelView)
    view.addSubview(rightLine)

    let gap: CGFloat = 8
    NSLayoutConstraint.activate([
        labelView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        labelView.centerYAnchor.constraint(equalTo: view.centerYAnchor),

        leftLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        leftLine.trailingAnchor.constraint(equalTo: labelView.leadingAnchor, constant: -gap),
        leftLine.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        leftLine.heightAnchor.constraint(equalToConstant: 1),

        rightLine.leadingAnchor.constraint(equalTo: labelView.trailingAnchor, constant: gap),
        rightLine.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -rightInset),
        rightLine.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        rightLine.heightAnchor.constraint(equalToConstant: 1)
    ])

    return view
}

public func popupRow(_ view: NSView? = nil, title: String, value: String, multiline: Bool = false) -> (LabelField, ValueField, NSView) {
    let lines: CGFloat = CGFloat(multiline ? value.filter { $0 == "\n" }.count + 1 : 1)
    let width = view?.frame.width ?? 0
    let height = multiline ? ((lines*16) + (22-16)): 22

    let rowView: NSView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

    let labelWidth = title.widthOfString(usingFont: .systemFont(ofSize: 12, weight: .regular)) + 4
    let labelView: LabelField = LabelField(frame: NSRect(x: isRTL ? width - labelWidth : 0, y: ((22-16)/2) + ((lines-1)*16), width: labelWidth, height: 16), title)
    let valueView: ValueField = ValueField(frame: NSRect(x: isRTL ? 0 : labelWidth, y: (22-16)/2, width: rowView.frame.width - labelWidth, height: multiline ? 16*lines : 16), value)

    if multiline {
        valueView.cell?.usesSingleLineMode = false
    }

    rowView.addSubview(labelView)
    rowView.addSubview(valueView)

    if let view = view as? NSStackView {
        rowView.heightAnchor.constraint(equalToConstant: rowView.bounds.height).isActive = true
        view.addArrangedSubview(rowView)
    } else if let view {
        view.addSubview(rowView)
    }

    return (labelView, valueView, rowView)
}

public func popupWithColorRow(_ view: NSView, color: NSColor, title: String, value: String) -> (ColorBlock, LabelField, ValueField) {
    let rowView: NSView = NSView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: 22))

    let width = rowView.frame.width
    let colorView: ColorBlock = ColorBlock(frame: NSRect(x: isRTL ? width - 13 : 3, y: 6, width: 10, height: 10), color: color)
    let labelWidth = min(180, title.widthOfString(usingFont: .systemFont(ofSize: 13, weight: .regular)) + 5)
    let labelView: LabelField = LabelField(frame: NSRect(x: isRTL ? width - 18 - labelWidth : 18, y: (22-16)/2, width: labelWidth, height: 16), title)
    let valueView: ValueField = ValueField(frame: NSRect(x: isRTL ? 0 : 18 + labelWidth, y: (22-16)/2, width: width - labelWidth - 18, height: 16), value)

    rowView.addSubview(colorView)
    rowView.addSubview(labelView)
    rowView.addSubview(valueView)

    if let view = view as? NSStackView {
        rowView.heightAnchor.constraint(equalToConstant: rowView.bounds.height).isActive = true
        view.addArrangedSubview(rowView)
    } else {
        view.addSubview(rowView)
    }

    return (colorView, labelView, valueView)
}

public class ColorView: NSView {
    public var inactiveColor: NSColor = NSColor.lightGray.withAlphaComponent(0.75)

    private var color: NSColor
    private var state: Bool

    public init(frame: NSRect = NSRect.zero, color: NSColor, state: Bool = false, radius: CGFloat = 2) {
        self.color = color
        self.state = state

        super.init(frame: frame)

        self.wantsLayer = true
        self.layer?.backgroundColor = (state ? self.color : self.inactiveColor).cgColor
        self.layer?.cornerRadius = radius
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setState(_ newState: Bool) {
        if newState != self.state {
            self.layer?.backgroundColor = (newState ? self.color : self.inactiveColor).cgColor
            self.state = newState
        }
    }

    public func setColor(_ newColor: NSColor) {
        guard self.color != newColor else { return }
        self.color = newColor
        self.layer?.backgroundColor = newColor.cgColor
    }
}

public enum IconScale {
    case small, medium, large, xlarge
}

public func iconFromSymbol(name: String, scale: IconScale) -> NSImage {
    let config: NSImage.SymbolConfiguration
    switch scale {
    case .small:
        config = NSImage.SymbolConfiguration(textStyle: .body, scale: .small)
    case .medium:
        config = NSImage.SymbolConfiguration(textStyle: .body, scale: .medium)
    case .large:
        config = NSImage.SymbolConfiguration(textStyle: .body, scale: .large)
    case .xlarge:
        config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular, scale: .large)
    }
    if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil), let icon = symbol.withSymbolConfiguration(config) {
        return icon
    }
    return NSImage()
}

public class ColorBlock: NSView {
    public init(frame: CGRect? = nil, toolTip: String? = nil, color: NSColor? = nil) {
        super.init(frame: frame != nil ? frame! : NSRect(x: 0, y: 0, width: 10, height: 10))

        self.wantsLayer = true
        self.layer?.backgroundColor = (color != nil ? color! : NSColor.lightGray.withAlphaComponent(0.75)).cgColor
        self.layer?.cornerRadius = 3

        if let toolTip {
            self.toolTip = toolTip
        }

        self.widthAnchor.constraint(equalToConstant: 10).isActive = true
        self.heightAnchor.constraint(equalToConstant: 10).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func set(color: NSColor? = nil) {
        let resolved = color ?? .lightGray.withAlphaComponent(0.75)
        self.effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = resolved.cgColor
        }
    }

    public func set(toolTip: String? = nil) {
        self.toolTip = toolTip
    }
}

public class PopupButton: NSButton {
    private var callback: (() -> Void)?

    public var currentState: Bool? = nil

    public init(toolTip: String? = nil, state: Bool? = nil, icon: String = "slider.horizontal.3", action: (() -> Void)? = nil) {
        self.callback = action
        self.currentState = state

        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 16))

        self.translatesAutoresizingMaskIntoConstraints = false
        self.wantsLayer = true
        self.layer?.cornerRadius = Constants.Popup.radius
        self.contentTintColor = .lightGray
        self.layer?.backgroundColor = NSColor.clear.cgColor

        self.bezelStyle = .regularSquare
        self.isBordered = false
        self.imageScaling = .scaleProportionallyDown
        self.image = iconFromSymbol(name: icon, scale: .medium)

        self.action = #selector(self.click)
        self.target = self
        if let toolTip {
            self.toolTip = toolTip
        }

        self.updateAppearance()

        self.widthAnchor.constraint(equalToConstant: self.frame.width).isActive = true
        self.heightAnchor.constraint(equalToConstant: self.frame.height).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func click() {
        self.callback?()
        if self.currentState != nil {
            self.currentState = !self.currentState!
        }
        self.updateAppearance()
    }

    private func updateAppearance() {
        guard let currentState else { return }

        if currentState {
            self.contentTintColor = .white
            self.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        } else {
            self.contentTintColor = .lightGray
            self.layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

public class SeparatorView: NSStackView {
    public init(label: String, button: NSView? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: Constants.Popup.separatorHeight))

        self.orientation = .horizontal
        self.alignment = .centerY
        self.distribution = .fill
        self.spacing = Constants.Popup.margins
        self.translatesAutoresizingMaskIntoConstraints = false

        let labelView: NSTextField = NSTextField(labelWithString: label)
        labelView.alignment = .center
        labelView.font = .systemFont(ofSize: 11)
        labelView.textColor = .secondaryLabelColor
        labelView.alphaValue = 0.65
        labelView.setContentHuggingPriority(.required, for: .horizontal)
        labelView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let leftLine = self.line()
        let rightLine = self.line()

        self.addArrangedSubview(leftLine)
        self.addArrangedSubview(labelView)
        self.addArrangedSubview(rightLine)

        if let button {
            self.addArrangedSubview(button)
        }

        NSLayoutConstraint.activate([
            self.heightAnchor.constraint(equalToConstant: Constants.Popup.separatorHeight),
            labelView.centerXAnchor.constraint(equalTo: self.centerXAnchor),
            labelView.centerYAnchor.constraint(equalTo: self.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func line() -> NSView {
        let view: NSView = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return view
    }
}

public class PopupDashboardDetailsRow: NSStackView {
    public let valueView: NSTextField

    public init(icon: String? = nil, title: String? = nil, dafaultValue: String = "") {
        self.valueView = NSTextField(labelWithString: dafaultValue)
        super.init(frame: NSRect.zero)

        self.orientation = .horizontal
        self.alignment = .centerY
        self.spacing = Constants.Popup.margins

        if let icon, let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil) {
            let image = NSImageView(image: symbol)
            image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            image.contentTintColor = .secondaryLabelColor
            image.widthAnchor.constraint(equalToConstant: 17).isActive = true
            self.addArrangedSubview(image)
        }

        let labels = NSStackView()
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 0

        self.valueView.font = .systemFont(ofSize: 12, weight: .semibold)
        labels.addArrangedSubview(self.valueView)

        if let title {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 8)
            label.textColor = .secondaryLabelColor
            labels.addArrangedSubview(label)
        }

        self.addArrangedSubview(labels)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class PopupValuesBlocks: NSStackView {
    public init() {
        super.init(frame: .zero)

        self.orientation = .horizontal
        self.alignment = .centerY
        self.distribution = .fillEqually
        self.spacing = Constants.Popup.spacing
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func addBlock(title: String, value: String = "", color: NSColor? = nil) -> NSTextField {
        let block = NSStackView()
        block.orientation = .vertical
        block.alignment = .centerX
        block.spacing = Constants.Popup.spacing

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 4
        header.setHuggingPriority(.required, for: .horizontal)
        if let color {
            header.addArrangedSubview(ColorBlock(color: color))
        }

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = title
        header.addArrangedSubview(label)
        block.addArrangedSubview(header)

        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: 16, weight: .semibold)
        field.alignment = .center
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel(title)
        block.addArrangedSubview(field)
        let first = self.arrangedSubviews.first
        self.addArrangedSubview(block)
        if let first {
            block.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
        }

        header.widthAnchor.constraint(lessThanOrEqualTo: block.widthAnchor).isActive = true
        field.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
        return field
    }
}
