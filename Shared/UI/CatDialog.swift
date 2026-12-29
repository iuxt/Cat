import SwiftUI

/// The same warning and cancellation behavior in an existing window or
/// in a standalone Finder command without a presenting scene.
struct CatDialog: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    let cancel: String?
    let critical: Bool

    init(title: String, message: String, button: String = AppLocalization.localized("OK"),
         cancel: String? = nil, critical: Bool = false) {
        self.title = title
        self.message = message
        self.button = button
        self.cancel = cancel
        self.critical = critical
    }

    /// Startup failures, the extension and windowless Finder actions need
    /// an application-modal response even when no SwiftUI scene exists.
    @MainActor @discardableResult
    func runModal() -> Bool {
        let content = DialogContent(dialog: self) { accepted in
            NSApplication.shared.stopModal(withCode: accepted ? .OK : .cancel)
        }
        let panel = NSPanel(contentViewController: NSHostingController(rootView: content))
        panel.styleMask = [.titled, .fullSizeContentView]
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.center()
        defer { panel.orderOut(nil) }
        let app = NSApplication.shared
        app.activate(ignoringOtherApps: true)
        return app.runModal(for: panel) == .OK
    }
}

extension View {
    func catDialog(_ presented: Binding<CatDialog?>, onConfirm: @escaping () -> Void = {}) -> some View {
        sheet(item: presented) { dialog in
            DialogContent(dialog: dialog) { accepted in
                guard presented.wrappedValue?.id == dialog.id else { return }
                presented.wrappedValue = nil
                if accepted { onConfirm() }
            }
            .presentationSizing(.fitted)
        }
    }
}

private struct DialogContent: View {
    let dialog: CatDialog
    let respond: (Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: dialog.critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .symbolRenderingMode(.multicolor)
                .accessibilityHidden(true)
            Text(dialog.title).font(.headline).multilineTextAlignment(.center)
            ViewThatFits(in: .vertical) {
                details.fixedSize(horizontal: false, vertical: true)
                ScrollView { details }
            }
            .frame(maxHeight: 280)
            HStack(spacing: 12) {
                if let cancel = dialog.cancel {
                    Button(cancel, role: .cancel) { respond(false) }
                        .keyboardShortcut(.defaultAction)
                    Button(dialog.button, role: .destructive) { respond(true) }
                } else {
                    Button(dialog.button) { respond(true) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        }
        // A standalone panel needs a focus target to receive Escape.
        .focusable()
        .focusEffectDisabled()
        .onExitCommand { respond(false) }
        .padding(24)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var details: some View {
        Text(dialog.message).font(.callout).multilineTextAlignment(.center).textSelection(.enabled)
    }
}
