import SwiftUI

extension EnvironmentValues {
    @Entry var isSettingsPageActive = true
}

/// Keep a single back page for quick switches. Identifying both pages by tab
/// preserves their SwiftUI state when their order changes.
@available(macOS 27, *)
struct SettingsPageStack<Content: View>: View {
    let selection: Tabs
    @ViewBuilder var content: (Tabs) -> Content
    @State private var recent: [Tabs] = []

    var body: some View {
        let pages = [selection] + recent.filter { $0 != selection }.prefix(1)
        ZStack {
            ForEach(pages) { tab in
                content(tab)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.isSettingsPageActive, tab == selection)
                    .opacity(tab == selection ? 1 : 0)
                    .disabled(tab != selection)
                    .allowsHitTesting(tab == selection)
                    .accessibilityHidden(tab != selection)
                    .zIndex(tab == selection ? 1 : 0)
            }
        }
        .onChange(of: selection, initial: true) { recent = pages }
    }
}

/// Scroll offsets outlive the mounted views. Only the scroll view itself needs
/// a live ScrollPosition, so user scrolling never invalidates the window.
struct SettingsPageScroll<Content: View>: View {
    let state: SettingsPageState
    @ViewBuilder var content: () -> Content
    @State private var position: ScrollPosition
    @Environment(\.isSettingsPageActive) private var isActive
    @Environment(\.isSettingsWindowVisible) private var windowVisible

    private var tracksPosition: Bool { isActive && windowVisible }

    init(state: SettingsPageState, @ViewBuilder content: @escaping () -> Content) {
        self.state = state
        self.content = content
        _position = State(initialValue: state.offset > 0 ? ScrollPosition(y: state.offset) : ScrollPosition())
    }

    var body: some View {
        ScrollView { content().environment(state) }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, offset in
                // Hidden monitor pages detach their controls and shrink to zero.
                if tracksPosition { state.offset = offset }
            }
            .onChange(of: tracksPosition) {
                if tracksPosition, state.offset > 0 { position.scrollTo(y: state.offset) }
            }
            .onChange(of: state.revealRequest) { position.scrollTo(edge: .top) }
    }
}
