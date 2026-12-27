import AppKit

/// GitHub provides display text only. The signed Sparkle feed determines which update to offer.
nonisolated struct GitHubRelease: Decodable {
    let tagName: String
    let body: String?
    let draft: Bool
    let prerelease: Bool

    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 3
        return URLSession(configuration: configuration)
    }()

    static func latest(using session: URLSession = defaultSession) async throws -> GitHubRelease {
        let url = URL(string: "https://api.github.com/repos/iuxt/Cat/releases/latest")!
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Cat-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(GitHubRelease.self, from: data)
    }

    func notes(for version: String) -> String? {
        guard !draft, !prerelease, tagName == "v\(version)" else { return nil }
        return body
    }
}

struct ReleaseNotes {
    private var lines: [String] = []
    private var history: URL?

    private init?(_ markdown: String, version: String) {
        for line in markdown.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line == "## Installation" { break }
            if line.isEmpty { continue }
            // Older GitHub-generated releases used a bare URL after "**Full Changelog**:".
            if line.hasPrefix("[Full commit history](") || line.hasPrefix("**Full Changelog**:") {
                let pattern = #/(https://github\.com/iuxt/Cat/(?:compare/v\d+\.\d+\.\d+\.\.\.|commits/)(v\d+\.\d+\.\d+))\)?$/#
                if let match = line.firstMatch(of: pattern), match.2 == "v\(version)" {
                    history = URL(string: String(match.1))
                }
                continue
            }
            lines.append(line)
        }
        if lines.isEmpty && history == nil { return nil }
    }

    static func render(release: GitHubRelease?, version: String, embedded: String?) -> NSAttributedString? {
        let fallback = embedded.flatMap { ReleaseNotes($0, version: version) }
        let remote = release?.notes(for: version).flatMap { ReleaseNotes($0, version: version) }
        guard let content = remote ?? fallback else { return nil }
        let history = content.history ?? fallback?.history
            ?? URL(string: "https://github.com/iuxt/Cat/commits/")!.appending(component: "v\(version)")
        return content.attributedText(history: history)
    }

    private func attributedText(history: URL) -> NSAttributedString {
        let text = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let bold = NSFont.boldSystemFont(ofSize: font.pointSize)
        let bulletIndent = ("• " as NSString).size(withAttributes: [.font: font]).width
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let link = NSAttributedString(string: AppLocalization.localized("Full commit history"),
                                      attributes: [.font: font, .link: history])
        for line in lines {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            style.paragraphSpacing = 5
            if line == "## Changelog" {
                // Keep the link visible above even a 100-entry list.
                let title = AppLocalization.localized("Changelog")
                style.paragraphSpacing = 8
                text.append(NSAttributedString(string: title + "    ", attributes: [.font: bold, .paragraphStyle: style]))
                text.append(link)
                text.append(NSAttributedString(string: "\n"))
                continue
            }
            let heading = line.hasPrefix("## ") || line.hasPrefix("### ")
            var value = line
            if heading {
                value = String(line.drop(while: { $0 == "#" || $0 == " " }))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                value = "• " + line.dropFirst(2)
                style.headIndent = bulletIndent
            }

            // Decode Markdown escapes without making arbitrary links in commit subjects clickable.
            let plain = try? AttributedString(markdown: value, options: options)
            text.append(NSAttributedString(string: (plain.map { String($0.characters) } ?? value) + "\n", attributes: [
                .font: heading ? bold : font, .paragraphStyle: style
            ]))
        }
        if !lines.contains("## Changelog") { text.append(link) }
        return text
    }
}
