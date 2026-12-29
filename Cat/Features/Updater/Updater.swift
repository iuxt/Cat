import AppKit
import Combine
import Sparkle

/// Keep one Sparkle session alive even when the settings window closes.
@MainActor
final class UpdateManager: ObservableObject {
    @Published private var sparkleReady = false
    @Published private(set) var isLoadingNotes = false
    var canCheckForUpdates: Bool { sparkleReady && !isLoadingNotes }

    private let notes = ReleaseNotesDelegate()
    private let controller: SPUStandardUpdaterController?

    init() {
        let receipt = Bundle.main.bundleURL.appending(path: "Contents/_MASReceipt/receipt")
        if FileManager.default.fileExists(atPath: receipt.path) {
            controller = nil
            sparkleReady = true
            return
        }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: notes
        )
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$sparkleReady)
    }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        if let controller {
            // Sparkle asks for display text synchronously. Prefetch only on a manual check.
            isLoadingNotes = true
            Task {
                notes.release = try? await GitHubRelease.latest()
                isLoadingNotes = false
                controller.checkForUpdates(nil)
            }
        } else if let url = URL(string: "macappstore://showUpdatesPage") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Sparkle owns the scrolling text view, update decisions, downloads and verification.
@MainActor
final class ReleaseNotesDelegate: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    var release: GitHubRelease?

    func standardUserDriverWillShowReleaseNotesText(
        _ releaseNotesAttributedString: NSAttributedString, forUpdate update: SUAppcastItem,
        withBundleDisplayVersion bundleDisplayVersion: String, bundleVersion: String
    ) -> NSAttributedString? {
        let version = update.versionString
        let embedded = update.itemDescriptionFormat == "markdown" ? update.itemDescription : nil
        return ReleaseNotes.render(release: release, version: version, embedded: embedded)
    }
}
