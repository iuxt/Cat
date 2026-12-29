//
//  DeleteConfirmation.swift
//  Cat
//
//  Permanent-delete confirmation UI, injected into ActionService so tests can
//  assert confirm/cancel without opening a modal.
//

import Foundation

/// Confirms permanent (non-Trash) deletes. Injected so tests can mock the alert.
@MainActor
protocol DeleteConfirmationProviding: AnyObject {
    func confirmPermanentDelete(paths: [String]) -> Bool
    func confirmArchiveDeletion(urls: [URL], extracting: Bool) -> Bool
}

@MainActor
final class AlertDeleteConfirmation: DeleteConfirmationProviding {
    private static let previewLimit = 5

    func confirmArchiveDeletion(urls: [URL], extracting: Bool) -> Bool {
        guard !urls.isEmpty else { return false }
        return Self.archiveDialog(urls: urls, extracting: extracting).runModal()
    }

    static func archiveDialog(urls: [URL], extracting: Bool) -> CatDialog {
        let title = extracting ? "Delete archives after extraction?" : "Delete originals after compression?"
        var lines = [String(format: AppLocalization.localized("Selected items: %lld"), Int64(urls.count))]
        lines += urls.prefix(previewLimit).map(\.path)
        if urls.count > previewLimit {
            lines.append(String(format: AppLocalization.localized("...and %lld more"), Int64(urls.count - previewLimit)))
        }
        if extracting { lines.append(AppLocalization.localized("All parts of split archives will also be deleted.")) }
        lines.append(AppLocalization.localized("This cannot be undone and will not move items to Trash."))
        return CatDialog(title: AppLocalization.localized(title), message: lines.joined(separator: "\n"),
                         button: AppLocalization.localized(extracting ? "Extract and Delete Archive" : "Compress and Delete"),
                         cancel: AppLocalization.localized("Cancel"))
    }

    func confirmPermanentDelete(paths: [String]) -> Bool {
        guard !paths.isEmpty else { return false }
        let title: String
        let message: String
        let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
        let irreversible = AppLocalization.localized("This cannot be undone and will not move items to Trash.")
        let optionHint = AppLocalization.localized("Tip: hold Option while choosing this action to skip the confirmation.")

        if names.count == 1 {
            title = String(format: AppLocalization.localized("Permanently delete “%@”?"), names[0])
            message = irreversible + "\n\n" + optionHint
        } else {
            title = String(format: AppLocalization.localized("Permanently delete %lld items?"), Int64(names.count))
            var listed = names.prefix(Self.previewLimit).joined(separator: "\n")
            let remainder = names.count - Self.previewLimit
            if remainder > 0 { listed += "\n" + String(format: AppLocalization.localized("...and %lld more"), Int64(remainder)) }
            message = listed + "\n\n" + irreversible + "\n\n" + optionHint
        }
        return CatDialog(title: title, message: message, button: AppLocalization.localized("Delete"),
                         cancel: AppLocalization.localized("Cancel")).runModal()
    }
}
