//
//  Icon.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 05/10/2026.
//  Using Swift 6.0.
//  Running on macOS 27.0.
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public class IconWidget: WidgetWrapper {
    private let symbol: String
    private var running = false
    private var canAnimate: Bool { config["Fan animation"] as? Bool ?? false }

    public init(title: String, config: NSDictionary, symbol: String) {
        self.symbol = symbol
        super.init(.icon, title: title, config: config)
    }

    public func setValue(_ value: Bool) {
        guard running != value else { return }
        running = value
        redraw()
    }

    override func display() -> AnyView {
        AnyView(StatusIcon(symbol: symbol, spinning: canAnimate && running && flag("animation")))
    }

    override func controls() -> AnyView {
        guard canAnimate else { return super.controls() }
        return AnyView(MonitorSection("Icon widget") {
            MonitorToggle("Animate icon", isOn: toggle("animation"))
        })
    }
}

private struct StatusIcon: View {
    let symbol: String
    let spinning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbol).font(.body)
            .symbolEffect(.rotate, options: .repeating.speed(0.67), isActive: spinning && !reduceMotion)
    }
}
