//
//  Text.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 08/09/2024
//  Using Swift 5.0
//  Running on macOS 14.6
//
//  Copyright © 2024 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class TextWidget: WidgetWrapper {
    private var value: String = ""
    private static let variableRegex = try? NSRegularExpression(pattern: "(\\$[a-zA-Z0-9_]+)(?:\\.([a-zA-Z0-9_]+))?")

    public init(title: String) {
        super.init(.text, title: title, frame: CGRect(
            x: 0,
            y: Constants.Widget.margin.y,
            width: 30 + (2*Constants.Widget.margin.x),
            height: Constants.Widget.chartHeight
        ))
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        var value: String = ""
        self.queue.sync {
            value = self.value
        }

        if value.isEmpty {
            self.setWidth(0)
            return
        }

        let valueSize: CGFloat = 12
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let stringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: valueSize, weight: .regular),
            NSAttributedString.Key.foregroundColor: NSColor.textColor,
            NSAttributedString.Key.paragraphStyle: style
        ]
        let attributedString = NSAttributedString(string: value, attributes: stringAttributes)
        let size = attributedString.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let width = min((size.width+Constants.Widget.margin.x*2).roundedUpToNearestTen(), 400)
        let origin: CGPoint = CGPoint(x: Constants.Widget.margin.x, y: (self.bounds.height-valueSize)/2)
        let rect = CGRect(x: origin.x, y: origin.y, width: width - (Constants.Widget.margin.x*2), height: valueSize)
        attributedString.draw(with: rect)

        self.setWidth(width)
    }

    public func setValue(_ newValue: String) {
        let updated = self.queue.sync { () -> Bool in
            guard self.value != newValue else { return false }
            self.value = newValue
            return true
        }
        guard updated else { return }
        DispatchQueue.main.async(execute: {
            self.needsDisplay = true
        })
    }

    public static func format(_ template: String, replacement: (String) -> String?) -> String {
        guard let regex = variableRegex else { return template }
        let source = template as NSString
        let result = NSMutableString(string: template)
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: source.length))
        for match in matches.reversed() {
            if let value = replacement(source.substring(with: match.range(at: 1))) {
                result.replaceCharacters(in: match.range, with: value)
            }
        }
        return result as String
    }
}
