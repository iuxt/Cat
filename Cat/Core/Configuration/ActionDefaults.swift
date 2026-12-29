extension RCAction {
    static let copyTo = RCAction(id: copyToID, name: "Copy To", idx: 20, icon: "doc.on.doc")
    static let moveTo = RCAction(id: moveToID, name: "Move To", idx: 21, icon: "folder")
    static let copyPath = RCAction(id: copyPathID, name: "Copy Path", enabled: true, idx: 0, icon: "doc.on.doc")
    static let deleteDirect = RCAction(id: deleteDirectID, name: "Delete Direct", enabled: true, idx: 1, icon: "trash")
    static let hideFileDir = RCAction(id: hideID, name: "Hide", enabled: false, idx: 2, icon: "eye.slash")
    static let unhideFileDir = RCAction(id: unhideID, name: "Unhide", enabled: false, idx: 3, icon: "eye")
    static let airdrop = RCAction(id: airDropID, name: "AirDrop", enabled: false, idx: 4, icon: "paperplane")
    static let checksum = RCAction(id: checksumID, name: "File Checksums", enabled: true, idx: 5, icon: "number.square")
    static let compressZip = RCAction(id: "compress-zip", name: "Compress to ZIP", idx: 6, icon: "archivebox")
    static let compressSevenZip = RCAction(id: "compress-7z", name: "Compress to 7Z", idx: 7, icon: "archivebox")
    static let compressTarGzip = RCAction(id: "compress-targz", name: "Compress to TAR.GZ", idx: 8, icon: "archivebox")
    static let extract = RCAction(id: "extract", name: "Extract Here", idx: 9, icon: "shippingbox")
    // Retained for legacy action dispatch; excluded from the available menu actions.
    static let compressEncryptedZip = RCAction(id: "compress-zip-encrypted", name: "Compress to Encrypted ZIP…", idx: 9, icon: "lock.doc")
    static let compressEncryptedSevenZip = RCAction(id: "compress-7z-encrypted", name: "Compress to Encrypted 7Z…", idx: 10, icon: "lock.doc")
    static let compress = RCAction(id: "compress", name: "Compress…", idx: 10, icon: "archivebox")
    static let compressZipSeparately = RCAction(id: "compress-zip-separately", name: "Compress to Separate ZIPs", idx: 11, icon: "archivebox")
    static let compressSevenZipSeparately = RCAction(id: "compress-7z-separately", name: "Compress to Separate 7Zs", idx: 12, icon: "archivebox")
    static let compressZipAndDelete = RCAction(id: "compress-zip-and-delete", name: "Compress to ZIP and Delete Originals", enabled: false, idx: 13, icon: "exclamationmark.triangle")
    static let compressSevenZipAndDelete = RCAction(id: "compress-7z-and-delete", name: "Compress to 7Z and Delete Originals", enabled: false, idx: 14, icon: "exclamationmark.triangle")
    static let compressZipSeparatelyAndDelete = RCAction(id: "compress-zip-separately-and-delete", name: "Compress to Separate ZIPs and Delete Originals", enabled: false, idx: 15, icon: "exclamationmark.triangle")
    static let compressSevenZipSeparatelyAndDelete = RCAction(id: "compress-7z-separately-and-delete", name: "Compress to Separate 7Zs and Delete Originals", enabled: false, idx: 16, icon: "exclamationmark.triangle")
    static let extractAndDelete = RCAction(id: "extract-and-delete", name: "Extract and Delete Archive", enabled: false, idx: 17, icon: "exclamationmark.triangle")
    static let autoExtract = RCAction(id: "auto-extract", name: "Auto Extract", idx: 18, icon: "shippingbox")
    static let pgpEncrypt = RCAction(id: pgpEncryptID, name: "Sign/Encrypt with PGP…", idx: 19, icon: "lock.doc")

    // The original five actions stay absent if omitted from an old configuration.
    // Additions also appear on upgrade, in their default menu order.
    static let all: [RCAction] = [.copyPath, .deleteDirect, .hideFileDir, .unhideFileDir, .airdrop] + additions

    private static let additions: [RCAction] = [
        .checksum, .compressZip, .compressSevenZip, .compressTarGzip, .extract, .compress,
        .compressZipSeparately, .compressSevenZipSeparately,
        .compressZipAndDelete, .compressSevenZipAndDelete,
        .compressZipSeparatelyAndDelete, .compressSevenZipSeparatelyAndDelete,
        .extractAndDelete, .autoExtract, .pgpEncrypt, .copyTo, .moveTo,
    ]

    private static let retired: [RCAction] = [.compressEncryptedZip, .compressEncryptedSevenZip]
    private static let namesByID = Dictionary(uniqueKeysWithValues: (all + retired).map { ($0.id, $0.name) })

    var displayName: String {
        guard let key = Self.namesByID[id] else { return name }
        return AppLocalization.localized(key)
    }

    /// Apply the same upgrade before publishing a restored backup or a stored menu.
    static func migrated(_ saved: [RCAction]) -> [RCAction] {
        let retiredIDs = Set(retired.map(\.id))
        var actions = saved.filter { !retiredIDs.contains($0.id) }
        guard !actions.isEmpty else { return [] }
        for index in actions.indices {
            let action = actions[index]
            if action.id == moveToID && action.icon == "folder.badge.arrow.forward" {
                actions[index].icon = moveTo.icon
            } else if destructiveArchiveIDs.contains(action.id),
                      ["archivebox", "shippingbox", "archivebox.badge.arrow.trianglehead.2.clockwise"].contains(action.icon) {
                actions[index].icon = extractAndDelete.icon
            }
        }

        let savedIDs = Set(actions.map(\.id))
        var last = actions.map(\.idx).max() ?? -1
        for var action in additions where !savedIDs.contains(action.id) {
            if last == Int.max {
                for index in actions.indices { actions[index].idx = index }
                last = actions.count - 1
            }
            last += 1
            action.idx = last
            actions.append(action)
        }
        return actions
    }
}

/// PGP is configured on its own page even though Finder lists it with common actions.
enum ActionSettingsGroup {
    case common, archives

    func contains(_ action: RCAction) -> Bool {
        action.id != RCAction.pgpEncryptID && action.isArchive == (self == .archives)
    }

    var defaults: [RCAction] {
        RCAction.all.filter { contains($0) }
    }
}
