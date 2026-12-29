import Sparkle
import SwiftUI
import WebKit

enum UpdateNotes {
    case loading
    case text(AttributedString)
    case html(String, URL?)

    static func embedded(_ item: SUAppcastItem, release: GitHubRelease?) -> Self? {
        guard let body = item.itemDescription, !body.isEmpty else { return nil }
        switch item.itemDescriptionFormat {
        case "markdown": return markdown(body, version: item.versionString, release: release)
        case "plain-text": return .text(AttributedString(body))
        default: return .html(body, nil)
        }
    }

    static func downloaded(_ download: SPUDownloadData, version: String, release: GitHubRelease?) -> Self {
        let encoding = download.textEncodingName.map {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding($0 as CFString)))
        } ?? .utf8
        let body = String(data: download.data, encoding: encoding) ?? String(decoding: download.data, as: UTF8.self)
        let ext = download.url.pathExtension.lowercased()
        switch download.mimeType?.lowercased() {
        case "text/markdown", "text/x-markdown": return markdown(body, version: version, release: release)
        case _ where ext == "md" || ext == "markdown": return markdown(body, version: version, release: release)
        case "text/plain": return .text(AttributedString(body))
        case _ where ext == "txt": return .text(AttributedString(body))
        default: return .html(body, download.url.deletingLastPathComponent())
        }
    }

    private static func markdown(_ body: String, version: String, release: GitHubRelease?) -> Self {
        .text(ReleaseNotes.render(release: release, version: version, embedded: body) ?? AttributedString(body))
    }
}

struct UpdateNotesView: View {
    let notes: UpdateNotes

    var body: some View {
        Group {
            switch notes {
            case .loading:
                ProgressView().controlSize(.small)
            case .text(let text):
                ScrollView {
                    Text(text)
                        .textSelection(.enabled)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            case .html(let body, let baseURL):
                LegacyHTMLNotes(html: body, baseURL: baseURL)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
    }
}

/// Legacy appcasts can contain HTML. Only the bytes delivered by Sparkle are
/// displayed. Scripts, external subresources and automatic navigation stay off.
private struct LegacyHTMLNotes: View {
    let html: String
    let baseURL: URL?
    @State private var page: WebPage?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let page {
                WebView(page).webViewLinkPreviews(.disabled).webViewContentBackground(.hidden)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task {
            let url = baseURL ?? URL(string: "about:blank")!
            var configuration = WebPage.Configuration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.defaultNavigationPreferences.allowsContentJavaScript = false
            let page = WebPage(configuration: configuration, navigationDecider: Links(baseURL: url, openURL: openURL))
            let header = """
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'">
            <style>:root { color-scheme: light dark; } body { font: 13px -apple-system; overflow-wrap: anywhere; }</style>
            """
            page.load(html: header + html, baseURL: url)
            self.page = page
        }
    }

    private struct Links: WebPage.NavigationDeciding {
        let baseURL: URL
        let openURL: OpenURLAction
        var initial = true

        mutating func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if initial && (url == baseURL || url.absoluteString == "about:blank") {
                initial = false
                return .allow
            }
            if action.navigationType == .linkActivated,
               ["http", "https", "macappstore", "macappstores", "itms-apps", "itms-appss"].contains(url.scheme?.lowercased() ?? "") {
                openURL(url)
            }
            return .cancel
        }
    }
}
