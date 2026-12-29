import Combine
import Sparkle
import SwiftUI

/// The application owns the update session. Closing Settings must not interrupt
/// a download, or lose the pending install and relaunch decision.
@MainActor
final class UpdateManager: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    private let driver = UpdateDriver()
    private let updater: SPUUpdater?

    init() {
        let receipt = Bundle.main.bundleURL.appending(path: "Contents/_MASReceipt/receipt")
        if FileManager.default.fileExists(atPath: receipt.path) {
            updater = nil
            canCheckForUpdates = true
            return
        }

        // Sparkle still owns appcast discovery, verification, installation and relaunch.
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        self.updater = updater
        driver.updater = updater
        do {
            try updater.start()
            updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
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
        if !updater.sessionInProgress {
            driver.beginCheck()
        }
        updater.checkForUpdates() // Sparkle refocuses an existing session.
    }
}
