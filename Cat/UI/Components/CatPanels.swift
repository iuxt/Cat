import SwiftUI

struct CatPanel<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content()
            .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.background), in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(.secondary.opacity(contrast == .increased ? 0.8 : 0.18))
                    .allowsHitTesting(false)
            }
    }
}

/// Inline searches have their own scope, separate from the window's sidebar search.
struct CatSearchField: View {
    let title: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(title, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onExitCommand {
                    if text.isEmpty { focused = false } else { text = "" }
                }
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(appLocalized: "Clear Search"))
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(.tint.opacity(focused ? 0.8 : 0), lineWidth: 2)
                .allowsHitTesting(false)
        }
    }
}
