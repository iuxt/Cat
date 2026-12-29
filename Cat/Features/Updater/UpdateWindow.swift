import Sparkle
import SwiftUI

struct UpdateWindow: View {
    let driver: UpdateDriver
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @FocusState private var focusesPrompt: Bool

    var body: some View {
        VStack {
            if driver.windowID == id, let screen = driver.screen {
                content(screen).padding(22)
            } else {
                Color.clear.windowDismissBehavior(.enabled)
                    .task {
                        // A locked installation window may still reject dismissal
                        // until SwiftUI applies the next layout. The view task is
                        // cancelled as soon as this specific window disappears.
                        for _ in 0..<12 {
                            guard !Task.isCancelled else { return }
                            dismiss()
                            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                        }
                    }
            }
        }
        .navigationTitle(sparkleText("Software Update"))
        .windowResizeAnchor(.center)
        .onDisappear { driver.windowClosed(id) }
    }

    @ViewBuilder private func content(_ screen: UpdateDriver.Screen) -> some View {
        switch screen {
        case .permission:
            VStack(spacing: 22) {
                header(sparkleText("Check for updates automatically?"),
                       message: sparkleText("Should %1$@ automatically check for updates? You can always check for updates manually from the %1$@ menu.", "Cat"))
                HStack {
                    Spacer()
                    Button(sparkleText("Don’t Check")) { driver.respond(.dismiss) }
                        .keyboardShortcut(.cancelAction)
                    Button(sparkleText("Check Automatically")) { driver.respond(.install) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .frame(width: 420)
            .fixedSize()
        case .offer(let offer):
            VStack(alignment: .leading, spacing: 18) {
                header(offer.title, message: offer.summary)
                if let notes = driver.notes {
                    UpdateNotesView(notes: notes, release: driver.release).frame(minHeight: 180, idealHeight: 260)
                }
                choices(offer)
            }
            .frame(minWidth: 490, idealWidth: 520, maxWidth: driver.notes == nil ? 520 : .infinity)
            .focusable()
            .focusEffectDisabled()
            .focused($focusesPrompt)
            .onAppear { focusesPrompt = true }
            .onExitCommand { driver.respond(.dismiss) }
        case .notice(let notice):
            VStack(alignment: .leading, spacing: 20) {
                header(notice.title, message: notice.message)
                HStack {
                    Spacer()
                    if let link = notice.link {
                        Button(link.label) {
                            openURL(link.url)
                            driver.respond(.dismiss)
                        }
                    }
                    Button(notice.button) { driver.respond(.dismiss) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .frame(width: 420)
            .fixedSize()
            .focusable()
            .focusEffectDisabled()
            .focused($focusesPrompt)
            .onAppear { focusesPrompt = true }
            .onExitCommand { driver.respond(.dismiss) }
        case .checking:
            progress(sparkleText("Checking for updates…"), fraction: nil)
                .windowMinimizeBehavior(.disabled)
                .windowDismissBehavior(.disabled)
        case .downloading:
            progress(sparkleText("Downloading update…"), fraction: driver.progress, detail: downloadStatus)
                .windowDismissBehavior(.disabled)
        case .extracting:
            progress(sparkleText("Extracting update…"), fraction: driver.progress, canCancel: false)
                .windowDismissBehavior(.disabled)
        case .ready:
            progress(sparkleText("Ready to Install"), fraction: 1, canCancel: false, ready: true)
                .onAppear { NSApp.requestUserAttention(.informationalRequest) }
                .windowDismissBehavior(.disabled)
        case .installing:
            progress(sparkleText("Installing update…"), fraction: nil, canCancel: false)
                .windowDismissBehavior(.disabled)
        }
    }

    private func header(_ title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image("Logo").resizable().scaledToFit().frame(width: 64, height: 64).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if !message.isEmpty { Text(message).textSelection(.enabled) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func choices(_ offer: UpdateOffer) -> some View {
        HStack {
            if offer.allowsSkipping {
                Button(sparkleText("Skip This Version")) { driver.respond(.skip) }
            }
            Spacer()
            if offer.allowsReminder {
                Button(sparkleText(offer.stage == .installing ? "Install on Quit" : "Remind Me Later")) {
                    driver.respond(.dismiss)
                }
            }
            if offer.informationOnly {
                Button(sparkleText("Learn More…")) {
                    if let url = offer.infoURL { openURL(url) }
                    driver.respond(.dismiss)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(offer.infoURL == nil)
            } else {
                Button(sparkleText(offer.stage == .installing ? "Install and Relaunch" : "Install Update")) {
                    driver.respond(.install)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    private var downloadStatus: String? {
        guard driver.received > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.zeroPadsFractionDigits = true
        let received = formatter.string(fromByteCount: Int64(clamping: driver.received))
        guard driver.expected > 0 else { return sparkleText("%@ downloaded", received) }
        let total = formatter.string(fromByteCount: Int64(clamping: max(driver.received, driver.expected)))
        return sparkleText("%@ of %@", received, total)
    }

    private func progress(_ title: String, fraction: Double?, detail: String? = nil, canCancel: Bool = true, ready: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image("Logo").resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                ProgressView(value: fraction).progressViewStyle(.linear).accessibilityLabel(title)
                HStack {
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                    Spacer()
                    if ready {
                        Button(sparkleText("Install and Relaunch")) { driver.respond(.install) }
                            .keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("SUStatusInstallAndRelaunch")
                    } else {
                        Button(sparkleText("Cancel")) { driver.respond(.dismiss) }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("SUStatusCancel")
                            .disabled(!canCancel)
                    }
                }
            }
        }
        .frame(width: 394)
        .fixedSize()
    }
}
