import AppKit
import Testing
@testable import Cat

struct UpdaterTests {
    @Test func releaseConfigurationRequiresSignedSparkleUpdates() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["SUFeedURL"] as? String == "https://github.com/iuxt/Cat/releases/latest/download/appcast.xml")
        let publicKey = try #require(info["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: publicKey)?.count == 32)
        #expect(info["SURequireSignedFeed"] as? Bool == true)
        #expect(info["SURequireFeedBundleIdentifier"] as? Bool == true)
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect(info["SUEnableAutomaticChecks"] as? Bool == false)
        #expect(info["CFBundleVersion"] as? String == info["CFBundleShortVersionString"] as? String)
    }

    @MainActor @Test func updateWindowUsesMatchingGitHubBodyAndLocalizedHistoryLink() async throws {
        let selector = NSSelectorFromString("standardUserDriverWillShowReleaseNotesText:forUpdate:withBundleDisplayVersion:bundleVersion:")
        #expect(ReleaseNotesDelegate().responds(to: selector))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseResponse.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let release = try await GitHubRelease.latest(using: session)
        let notes = try #require(ReleaseNotes.render(release: release, version: "2.0.0", embedded: "Fallback"))
        let lines = notes.string.split(whereSeparator: \.isNewline)
        #expect(lines.first == "Highlights")
        let header = try #require(lines.dropFirst().first)
        #expect(header.hasPrefix(AppLocalization.localized("Changelog")))
        #expect(header.contains(AppLocalization.localized("Full commit history")))
        #expect(notes.string.contains("• 更新 [Finder] *support* & `tools`"))
        #expect(notes.string.contains(String(repeating: "long text ", count: 200).trimmingCharacters(in: .whitespaces)))
        #expect(!notes.string.contains("Download the DMG"))
        #expect(!notes.string.contains("Fallback"))
        #expect(historyLink(notes) == "https://github.com/iuxt/Cat/compare/v1.0.0...v2.0.0")
    }

    @MainActor @Test func staleOrMissingGitHubNotesFallBackToTheSignedFeed() throws {
        let embedded = "## Changelog\n\n- Signed change\n\n[Full commit history](https://github.com/iuxt/Cat/commits/v2.0.0)"
        let releases: [GitHubRelease?] = [
            nil,
            GitHubRelease(tagName: "v1.0.0", body: "Old", draft: false, prerelease: false),
            GitHubRelease(tagName: "v2.0.0", body: "Draft", draft: true, prerelease: false),
            GitHubRelease(tagName: "v2.0.0", body: "Beta", draft: false, prerelease: true),
            GitHubRelease(tagName: "v2.0.0", body: nil, draft: false, prerelease: false),
            GitHubRelease(tagName: "v2.0.0", body: " \r\n ", draft: false, prerelease: false)
        ]
        for release in releases {
            let notes = try #require(ReleaseNotes.render(release: release, version: "2.0.0", embedded: embedded))
            #expect(notes.string.contains("Signed change"))
            #expect(historyLink(notes) == "https://github.com/iuxt/Cat/commits/v2.0.0")
        }
        #expect(ReleaseNotes.render(release: nil, version: "2.0.0", embedded: nil) == nil)
    }

    @MainActor @Test func legacyBodiesRetainTextAndOnlyLinkToThisRelease() throws {
        let compare = "https://github.com/iuxt/Cat/compare/v1.0.0...v2.0.0"
        let history = "https://github.com/iuxt/Cat/commits/v2.0.0"
        for (footer, expected) in [
            ("**Full Changelog**: \(compare)", compare),
            ("", history),
            ("[Full commit history](https://example.com/compare/v1.0.0...v2.0.0)", history),
            ("[Full commit history](https://github.com/iuxt/Cat/commits/v1.0.0)", history)
        ] {
            let release = GitHubRelease(tagName: "v2.0.0", body: "A change\n\(footer)", draft: false, prerelease: false)
            let notes = try #require(ReleaseNotes.render(release: release, version: "2.0.0", embedded: nil))
            #expect(notes.string.contains("A change"))
            #expect(historyLink(notes) == expected)
        }
    }

    private func historyLink(_ notes: NSAttributedString) -> String? {
        let range = (notes.string as NSString).range(of: AppLocalization.localized("Full commit history"))
        guard range.location != NSNotFound else { return nil }
        return (notes.attribute(.link, at: range.location, effectiveRange: nil) as? URL)?.absoluteString
    }
}

private final class ReleaseResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        #expect(url.absoluteString == "https://api.github.com/repos/iuxt/Cat/releases/latest")
        let body = [
            "### Highlights", "## Changelog", "- 更新 \\[Finder\\] \\*support\\* \\& \\`tools\\`",
            "- " + String(repeating: "long text ", count: 200),
            "[Full commit history](https://github.com/iuxt/Cat/compare/v1.0.0...v2.0.0)",
            "## Installation", "Download the DMG"
        ].joined(separator: "\r\n")
        let payload: [String: Any] = ["tag_name": "v2.0.0", "body": body, "draft": false, "prerelease": false]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
