import SwiftUI

struct CatProgressBar: View {
    let fraction: Double?
    let accessibilityLabel: String

    var body: some View {
        ProgressView(value: fraction.map { min(1, max(0, $0)) }, total: 1)
            .progressViewStyle(.linear)
            .controlSize(.small)
            .accessibilityLabel(accessibilityLabel)
    }
}
