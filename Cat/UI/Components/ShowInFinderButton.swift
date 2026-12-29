import SwiftUI

struct ShowInFinderButton: View {
    let urls: [URL]

    var body: some View {
        Button(AppLocalization.localized("Show in Finder")) {
            DesktopActions.reveal(urls)
        }
    }
}
