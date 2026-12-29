//
//  Label.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 30/03/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

struct VerticalLabel: View {
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(title.uppercased().prefix(3).enumerated()), id: \.offset) { _, character in
                Text(String(character)).font(.system(size: 7)).frame(width: 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

public class LabelWidget: WidgetWrapper {
    init(title: String, config: NSDictionary) {
        super.init(.label, title: title, config: config)
    }

    override func display() -> AnyView { AnyView(VerticalLabel(title: title)) }
}
