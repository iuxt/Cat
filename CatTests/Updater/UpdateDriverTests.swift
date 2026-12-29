import Sparkle
import SwiftUI
import Testing
@testable import Cat

@MainActor @Suite(.serialized)
struct UpdateDriverTests {
    private func offer(critical: Bool = false, major: Bool = false, information: Bool = false) -> UpdateOffer {
        UpdateOffer(version: "2.0.0", stage: .notDownloaded, critical: critical, major: major, informationOnly: information,
                    infoURL: information ? URL(string: "https://example.com") : nil, automaticChecks: false)
    }

    @Test func offersRespectSparkleChoicesAndOnlyReplyOnce() throws {
        let driver = UpdateDriver(windows: ToolWindowRequests())
        var choices = [SPUUserUpdateChoice]()
        let normal = offer()
        #expect(!normal.allowsReminder)
        #expect(normal.allowsSkipping)
        #expect(!offer(critical: true).allowsSkipping)
        #expect(offer(critical: true, major: true).allowsSkipping)
        driver.presentOffer(normal, notes: nil) { choices.append($0) }
        let firstID = try #require(driver.windowID)
        driver.respond(.skip)
        driver.respond(.install)
        #expect(choices == [.skip])
        driver.presentOffer(offer(information: true), notes: nil) { choices.append($0) }
        driver.windowClosed(firstID)
        driver.respond(.install)
        #expect(choices == [.skip])
        driver.respond(.dismiss)
        #expect(choices == [.skip, .dismiss])
        driver.presentOffer(offer(critical: true), notes: nil) { choices.append($0) }
        driver.respond(.skip)
        driver.respond(.install)
        #expect(choices == [.skip, .dismiss, .install])
    }

    @Test func permissionDoesNotOptIntoDownloadsOrProfiling() throws {
        let driver = UpdateDriver(windows: ToolWindowRequests())
        var response: SUUpdatePermissionResponse?
        driver.show(SPUUpdatePermissionRequest(systemProfile: [])) { response = $0 }
        driver.respond(.dismiss)
        #expect(response?.automaticUpdateChecks == false)
        #expect(response?.sendSystemProfile == false)
        #expect(response?.automaticUpdateDownloading == nil)
    }

    @Test func cancellingBeforeSparkleStartsDoesNotReopenTheWindow() throws {
        let driver = UpdateDriver(windows: ToolWindowRequests())
        var cancellations = 0
        driver.beginCheck { throw URLError(.notConnectedToInternet) }
        driver.respond(.dismiss)
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        #expect(cancellations == 1)
        #expect(driver.windowID == nil)
        #expect(driver.screen == nil)
    }

    @Test func updatesHandleUnknownLengthsCancellationAndLateCallbacks() throws {
        let driver = UpdateDriver(windows: ToolWindowRequests())
        var cancellations = 0
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        driver.windowClosed(try #require(driver.windowID))
        driver.respond(.dismiss)
        #expect(cancellations == 1)
        driver.showDownloadInitiated { cancellations += 1 }
        driver.showDownloadDidReceiveData(ofLength: 10)
        #expect(driver.progress == nil)
        driver.showDownloadDidReceiveExpectedContentLength(20)
        #expect(driver.progress == 0.5)
        driver.showDownloadDidReceiveExpectedContentLength(5)
        #expect(driver.progress == 1)
        driver.showDownloadDidReceiveExpectedContentLength(0)
        #expect(driver.progress == nil)
        driver.respond(.dismiss)
        #expect(cancellations == 2)
        driver.showDownloadInitiated { cancellations += 1 }
        #expect(driver.progress == nil && driver.received == 0)
        driver.showDownloadDidStartExtractingUpdate()
        driver.showExtractionReceivedProgress(0.75)
        driver.showDownloadDidReceiveData(ofLength: 17)
        driver.respond(.dismiss)
        #expect(driver.progress == 0.75)
        #expect(cancellations == 2)
        driver.dismissUpdateInstallation()
        #expect(driver.screen == nil)
    }

    @Test func noticesWaitForAcknowledgementAndAllowRetryingDeferredQuit() throws {
        let driver = UpdateDriver(windows: ToolWindowRequests())
        var acknowledgements = 0
        let error = NSError(domain: "test", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Update information",
            NSLocalizedRecoverySuggestionErrorKey: "Further details"
        ])
        driver.showUpdateNotFoundWithError(error) { acknowledgements += 1 }
        guard case let .notice(notice) = driver.screen else {
            Issue.record("Missing update notice")
            return
        }
        #expect(notice.title == "Update information")
        #expect(notice.message == "Further details")
        #expect(acknowledgements == 0)
        driver.respond(.dismiss)
        driver.showUpdaterError(error) { acknowledgements += 1 }
        driver.windowClosed(try #require(driver.windowID))
        #expect(acknowledgements == 2)
        var retries = 0
        driver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        #expect(driver.windowID == nil)
        driver.showUpdateInFocus()
        driver.respond(.install)
        #expect(retries == 1)
        driver.showUpdateInstalledAndRelaunched(true) { acknowledgements += 1 }
        #expect(acknowledgements == 3 && driver.windowID == nil)
        driver.showUpdateInstalledAndRelaunched(false) { acknowledgements += 1 }
        #expect(acknowledgements == 3 && driver.windowID != nil)
        driver.respond(.dismiss)
        #expect(acknowledgements == 4)
    }

    private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<160 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Update window did not reach the expected state", sourceLocation: sourceLocation)
    }

    // Exercise the app's actual WindowGroup with local callbacks only. No request to
    // an appcast, installer or actual relaunch is involved.
    @Test func checkingWindowAppearsBeforeSparkleAndReleaseNotesRespond() async throws {
        let driver = UpdateDriver()
        let title = sparkleText("Software Update")
        func window() -> NSWindow? { NSApp.windows.first { $0.title == title && $0.isVisible } }
        let (releases, response) = AsyncStream<GitHubRelease>.makeStream()
        defer {
            response.finish()
            driver.dismissUpdateInstallation()
            window()?.close()
        }
        driver.beginCheck {
            for await release in releases { return release }
            throw CancellationError()
        }
        let id = try #require(driver.windowID)
        try await waitFor { window() != nil }
        let current = try #require(window())
        driver.showUserInitiatedUpdateCheck { Issue.record("Unexpected cancellation") }
        #expect(driver.windowID == id)
        driver.presentOffer(offer(), notes: .markdown("Fallback", version: "2.0.0")) { _ in }
        #expect(driver.release == nil)
        response.yield(GitHubRelease(tagName: "v2.0.0", body: "Latest", draft: false, prerelease: false))
        try await waitFor { driver.release?.body == "Latest" }
        #expect(driver.windowID == id)
        driver.respond(.dismiss)
        #expect(driver.release == nil)
        try await waitFor { !current.isVisible }
    }

    @Test func updateWindowDismissesWhenSparkleCompletes() async throws {
        let driver = UpdateDriver()
        let title = sparkleText("Software Update")
        func window() -> NSWindow? { NSApp.windows.first { $0.title == title && $0.isVisible } }
        defer {
            driver.dismissUpdateInstallation()
            window()?.close()
        }
        for step in 0..<3 {
            var installed = false
            switch step {
            case 0: driver.showDownloadDidStartExtractingUpdate()
            case 1: driver.showReady { installed = $0 == .install }
            default: driver.showInstallingUpdate(withApplicationTerminated: true) {}
            }
            try await waitFor { window() != nil }
            let current = try #require(window())
            #expect(current.frame.width >= 390)
            if step == 1 {
                driver.respond(.install)
                #expect(installed)
            } else {
                driver.dismissUpdateInstallation()
            }
            try await waitFor { !current.isVisible }
        }
    }

    @Test func offerKeyboardShortcutsRespondOnlyOnce() async throws {
        let driver = UpdateDriver()
        let title = sparkleText("Software Update")
        func window() -> NSWindow? { NSApp.windows.first { $0.title == title && $0.isVisible } }
        defer {
            driver.dismissUpdateInstallation()
            window()?.close()
        }
        for (key, code, choice) in [("\r", UInt16(36), SPUUserUpdateChoice.install), ("\u{1B}", UInt16(53), .dismiss)] {
            var choices = [SPUUserUpdateChoice]()
            var cancelled = false
            driver.showUserInitiatedUpdateCheck { cancelled = true }
            try await waitFor { window() != nil }
            let current = try #require(window())
            driver.presentOffer(offer(), notes: .text(AttributedString("Test"))) { choices.append($0) }
            try await waitFor { current.frame.height >= 300 }
            #expect(!cancelled)
            current.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(120))
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: current.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
            ))
            current.sendEvent(event)
            try await waitFor { !current.isVisible }
            #expect(choices == [choice])
        }
    }
}
