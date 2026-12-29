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

import SwiftUI

public class TextWidget: WidgetWrapper {
    private var value = ""
    private static let variableRegex = try? NSRegularExpression(pattern: "(\\$[a-zA-Z0-9_]+)(?:\\.([a-zA-Z0-9_]+))?")

    public init(title: String) { super.init(.text, title: title) }

    override func display() -> AnyView {
        guard !value.isEmpty else { return AnyView(Image(systemName: "nosign")) }
        return AnyView(Text(value).font(.system(size: 12)).frame(maxWidth: 400))
    }

    public func setValue(_ newValue: String) {
        guard value != newValue else { return }
        value = newValue
        redraw()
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
