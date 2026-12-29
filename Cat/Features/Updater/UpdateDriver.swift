import Sparkle
import SwiftUI

/// Reuse the translations shipped with the same Sparkle framework that produces
/// the update errors and recovery suggestions.
func sparkleText(_ key: String, _ arguments: String...) -> String {
    let format = Bundle(for: SPUUpdater.self).localizedString(forKey: key, value: key, table: "Sparkle")
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

struct UpdateOffer {
    let version: String
    let stage: SPUUserUpdateStage
    let critical: Bool
    let major: Bool
    let informationOnly: Bool
    let infoURL: URL?
    let automaticChecks: Bool

    var allowsSkipping: Bool { !critical || major }
    var allowsReminder: Bool { automaticChecks && allowsSkipping }

    var title: String {
        if critical { return sparkleText("An important update to %@ is ready to install", "Cat") }
        return sparkleText(stage == .notDownloaded ? "A new version of %@ is available!" : "A new version of %@ is ready to install!", "Cat")
    }

    var summary: String {
        let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        if informationOnly {
            return sparkleText("%@ %@ is now available—you have %@. Would you like to learn more about this update on the web?", "Cat", version, installed)
        }
        if stage == .notDownloaded {
            return sparkleText(critical
                ? "%@ %@ is now available—you have %@. This is an important update; would you like to download it now?"
                : "%@ %@ is now available—you have %@. Would you like to download it now?", "Cat", version, installed)
        }
        return sparkleText(critical
            ? "%1$@ %2$@ has been downloaded and is ready to use! This is an important update; would you like to install it and relaunch %1$@ now?"
            : "%1$@ %2$@ has been downloaded and is ready to use! Would you like to install it and relaunch %1$@ now?", "Cat", version)
    }
}

struct UpdateNotice {
    let title: String
    let message: String
    var button = AppLocalization.localized("OK")
    var link: (label: String, url: URL)?

    static func noUpdate(_ error: NSError) -> Self {
        var notice = Self(title: error.localizedDescription, message: error.localizedRecoverySuggestion ?? "")
        guard let item = error.userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem,
              let reason = error.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber else { return notice }
        switch SPUNoUpdateFoundReason(rawValue: reason.int32Value) {
        case .onLatestVersion, .onNewerThanLatestVersion:
            if let url = item.fullReleaseNotesURL ?? item.releaseNotesURL { notice.link = (sparkleText("Version History"), url) }
        case .systemIsTooNew, .systemIsTooOld, .hardwareDoesNotSupportARM64:
            if let url = item.infoURL { notice.link = (sparkleText("Learn More…"), url) }
        default: break
        }
        return notice
    }
}

@MainActor @Observable
final class UpdateDriver: NSObject, SPUUserDriver {
    enum Screen {
        case permission, checking, offer(UpdateOffer), downloading, extracting, ready, installing, notice(UpdateNotice)
    }

    private(set) var screen: Screen?
    private(set) var windowID: UUID?
    private(set) var notes: UpdateNotes?
    private(set) var received: UInt64 = 0
    private(set) var expected: UInt64 = 0
    private(set) var progress: Double?

    private(set) var release: GitHubRelease?
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var cancelledBeforeCheck = false
    @ObservationIgnored weak var updater: SPUUpdater?
    @ObservationIgnored private var reply: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var retryTermination: (() -> Void)?
    @ObservationIgnored private var version: String?
    private let windows: ToolWindowRequests

    init(windows: ToolWindowRequests = .shared) {
        self.windows = windows
        super.init()
    }

    private func present(_ screen: Screen, reply: ((SPUUserUpdateChoice) -> Void)? = nil) {
        if case .notice = screen { clearRelease() }
        self.reply = reply
        self.screen = screen
        guard windowID == nil else { return }
        windowID = UUID()
        showUpdateInFocus()
    }

    func showUpdateInFocus() {
        if let id = windowID {
            windows.show(id: id) { [weak self] _ in
                if let self { UpdateWindow(driver: self, id: id) }
            }
        } else if let retryTermination {
            present(.ready) { choice in
                if choice == .install { retryTermination() }
            }
        }
    }

    /// Clear the reply before invoking Sparkle. It can synchronously issue the
    /// next callback, and closing the old scene can also trigger onDisappear.
    func respond(_ choice: SPUUserUpdateChoice) {
        guard let reply else { return }
        if case .offer(let offer) = screen {
            guard choice != .skip || offer.allowsSkipping else { return }
            guard choice != .install || !offer.informationOnly else { return }
        }
        closeWindow()
        reply(choice)
    }

    func windowClosed(_ id: UUID) {
        guard id == windowID else { return }
        if reply != nil {
            respond(.dismiss)
        } else {
            windowID = nil
        }
    }

    private func clearRelease() {
        releaseTask?.cancel()
        releaseTask = nil
        release = nil
    }

    private func closeWindow() {
        clearRelease()
        reply = nil
        notes = nil
        screen = nil
        windowID = nil
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // Cat does not request profiling and disables automatic downloads.
        present(.permission) { choice in
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: choice == .install, sendSystemProfile: false))
        }
    }

    func beginCheck(loadRelease: @escaping @MainActor () async throws -> GitHubRelease = { try await GitHubRelease.latest() }) {
        // Sparkle probes the installer before supplying its cancellation handler.
        cancelledBeforeCheck = false
        present(.checking) { [weak self] _ in self?.cancelledBeforeCheck = true }
        clearRelease()
        releaseTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let release = try? await loadRelease()
            guard !Task.isCancelled else { return }
            self?.release = release
        }
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        if cancelledBeforeCheck {
            cancelledBeforeCheck = false
            cancellation()
            return
        }
        present(.checking) { _ in cancellation() }
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let offer = UpdateOffer(version: item.displayVersionString, stage: state.stage, critical: item.isCriticalUpdate,
                                major: item.isMajorUpgrade, informationOnly: item.isInformationOnlyUpdate, infoURL: item.infoURL,
                                automaticChecks: updater?.automaticallyChecksForUpdates == true)
        let notes: UpdateNotes? = item.releaseNotesURL != nil ? .loading : UpdateNotes.embedded(item)
        presentOffer(offer, notes: notes, reply: reply)
    }

    func presentOffer(_ offer: UpdateOffer, notes: UpdateNotes?, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        version = offer.version
        self.notes = notes
        present(.offer(offer), reply: reply)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        guard case .offer = screen else { return }
        notes = UpdateNotes.downloaded(downloadData, version: version ?? "")
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        guard case .offer = screen else { return }
        notes = .text(AttributedString(error.localizedDescription))
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        present(.notice(.noUpdate(error as NSError))) { _ in acknowledgement() }
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let suggestion = (error as NSError).localizedRecoverySuggestion
        let notice = UpdateNotice(title: suggestion == nil ? sparkleText("Update Error!") : error.localizedDescription,
                                  message: suggestion ?? error.localizedDescription, button: sparkleText("Cancel Update"))
        present(.notice(notice)) { _ in acknowledgement() }
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        received = 0
        expected = 0
        progress = nil
        present(.downloading) { _ in cancellation() }
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        guard case .downloading = screen else { return }
        expected = length
        showDownloadDidReceiveData(ofLength: 0)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard case .downloading = screen else { return }
        received += min(length, UInt64.max - received)
        progress = expected > 0 ? min(1, Double(received) / Double(expected)) : nil
    }

    func showDownloadDidStartExtractingUpdate() {
        progress = 0
        present(.extracting)
    }

    func showExtractionReceivedProgress(_ value: Double) {
        guard case .extracting = screen, value.isFinite else { return }
        progress = min(1, max(0, value))
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        present(.ready, reply: reply)
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        if terminated {
            retryTermination = nil
            present(.installing)
        } else {
            // Quit can be delayed. Sparkle will ask to refocus if the user tries again.
            retryTermination = retryTerminatingApplication
            closeWindow()
        }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        retryTermination = nil
        guard !relaunched else {
            closeWindow()
            acknowledgement()
            return
        }
        let message = version.map { sparkleText("%@ is now updated to version %@!", "Cat", $0) }
            ?? sparkleText("%@ is now updated!", "Cat")
        present(.notice(UpdateNotice(title: sparkleText("Update Installed"), message: message))) { _ in acknowledgement() }
    }

    func dismissUpdateInstallation() {
        closeWindow()
        cancelledBeforeCheck = false
        retryTermination = nil
        version = nil
    }
}
