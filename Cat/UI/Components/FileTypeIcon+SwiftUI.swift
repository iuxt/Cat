import SwiftUI

extension FileTypeIcon {
    var swiftUIImage: Image {
        switch self {
        case .image(let icon):
            return Image(nsImage: icon)
        case .symbol(let name):
            // Imported configurations can refer to obsolete or invalid symbols.
            // Image(systemName:) has no failable initializer for that case.
            let available = name == "doc" || NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
            return Image(systemName: available ? name : "doc")
        }
    }
}
