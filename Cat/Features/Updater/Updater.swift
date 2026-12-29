import Combine
import Sparkle
import SwiftUI

/// The application owns the update session. Closing Settings must not interrupt
/// a download, or lose the pending install and relaunch decision.
@MainActor
final class UpdateManager: ObservableObject {
    @Published private var sparkleReady = false
    @Published private(set) var isLoadingNotes = false
    var canCheckForUpdates: Bool { sparkleReady && !isLoadingNotes }

    private let driver = UpdateDriver()
    private let updater: SPUUpdater?

    init() {
        let receipt = Bundle.main.bundleURL.appending(path: "Contents/_MASReceipt/receipt")
        if FileManager.default.fileExists(atPath: receipt.path) {
            updater = nil
            sparkleReady = true
            return
        }

        // Sparkle still owns appcast discovery, verification, installation and relaunch.
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        self.updater = updater
        driver.updater = updater
        do {
            try updater.start()
            updater.publisher(for: \.canCheckForUpdates).assign(to: &$sparkleReady)
        } catch {
            driver.showUpdaterError(error, acknowledgement: {})
        }
    }

    func checkForUpdates(openURL: OpenURLAction) {
        guard canCheckForUpdates else { return }
        guard let updater else {
            if let url = URL(string: "macappstore://showUpdatesPage") { openURL(url) }
            return
        }
        if updater.sessionInProgress {
            updater.checkForUpdates() // Ask Sparkle to focus the current session.
            return
        }
        isLoadingNotes = true
        Task {
            driver.release = try? await GitHubRelease.latest()
            isLoadingNotes = false
            updater.checkForUpdates()
        }
    }
}
