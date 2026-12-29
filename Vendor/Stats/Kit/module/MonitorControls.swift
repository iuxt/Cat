//
//  MonitorControls.swift
//  Kit
//

import SwiftUI

/// Use the same grouped layout as Cat's settings without nesting another form or scroll view.
public struct MonitorSection<Content: View>: View {
    private let title: String
    private let footer: String?
    private let content: Content
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        VStack(alignment: .leading, spacing: 9) {
            Text(localizedString(title)).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id {
                            Divider().padding(.horizontal, 16)
                        }
                    }
                }
            }
            .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                        : AnyShapeStyle(.background), in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(.secondary.opacity(contrast == .increased ? 0.8 : 0.18)).allowsHitTesting(false)
            }
            if let footer {
                Text(footer).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

public struct MonitorRow<Content: View>: View {
    private let title: String
    private let detail: String?
    private let content: Content

    public init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(localizedString(title))
                if let detail {
                    Text(localizedString(detail)).font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            content
        }
        .frame(minHeight: 32)
        .padding(.horizontal, 16)
        .padding(.vertical, detail == nil ? 6 : 10)
    }
}

public struct MonitorToggle: View {
    private let title: String
    private let detail: String?
    @Binding private var isOn: Bool

    public init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    public var body: some View {
        MonitorRow(title, detail: detail) {
            Toggle(localizedString(title), isOn: $isOn)
                .labelsHidden().toggleStyle(.switch)
                .accessibilityHint(detail.map { localizedString($0) } ?? "")
        }
    }
}

public struct MonitorPicker: View {
    private let title: String
    private let items: [KeyValue_p]
    @Binding private var selection: String

    public init(_ title: String, items: [KeyValue_p], selection: Binding<String>) {
        self.title = title
        self.items = items
        self._selection = selection
    }

    public init(_ title: String, items: [KeyValue_p], selection: Binding<Int>) {
        self.init(title, items: items, selection: Binding(
            get: { String(selection.wrappedValue) },
            set: { if let value = Int($0) { selection.wrappedValue = value } }
        ))
    }

    public var body: some View {
        MonitorRow(title) {
            Picker(localizedString(title), selection: $selection) {
                MonitorPickerOptions(items: items)
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct MonitorPickerOptions: View {
    let items: [KeyValue_p]

    var body: some View {
        // A menu can contain more than one separator with the same key.
        ForEach(items.indices, id: \.self) { index in
            let item = items[index]
            if item.key.hasPrefix("separator") {
                Divider()
            } else {
                Text(localizedString(item.value)).tag(item.key)
            }
        }
    }
}

public struct MonitorColorPicker: View {
    private let title: String
    private let items: [SColor]
    @Binding private var selection: String

    public init(_ title: String, items: [SColor] = SColor.allColors, selection: Binding<String>) {
        self.title = title
        self.items = items
        self._selection = selection
    }

    @Environment(\.self) private var environment
    private var color: Color { SColor.fromString(selection).color }

    public var body: some View {
        MonitorRow(title) {
            Picker(localizedString(title), selection: Binding(
                get: {
                    // Older widget plists use "systemAccent" for the "system" palette item.
                    let selected = SColor.fromString(selection)
                    return selected.isCustom ? "custom" : selected.key
                },
                set: { selection = $0 == "custom" ? SColor.custom(color, in: environment).key : $0 }
            )) {
                MonitorPickerOptions(items: items)
                Divider()
                Text(localizedString("Custom...")).tag("custom")
            }
            .labelsHidden()
            .fixedSize()
            ColorPicker(localizedString(title), selection: Binding(
                get: { color },
                set: { selection = SColor.custom($0, in: environment).key }
            ), supportsOpacity: false)
            .labelsHidden()
        }
    }
}
