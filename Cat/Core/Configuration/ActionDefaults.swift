extension RCAction {
    static let copyTo = RCAction(id: copyToID, name: "Copy To", idx: 20, icon: "doc.on.doc")
    static let moveTo = RCAction(id: moveToID, name: "Move To", idx: 21, icon: "folder")
    static let copyPath = RCAction(id: "copy-path", name: "Copy Path", enabled: true, idx: 0, icon: "doc.on.doc")
    static let deleteDirect = RCAction(id: "delete-direct", name: "Delete Direct", enabled: true, idx: 1, icon: "trash")
    static let hideFileDir = RCAction(id: "hide", name: "Hide", enabled: false, idx: 2, icon: "eye.slash")
    static let unhideFileDir = RCAction(id: "unhide", name: "Unhide", enabled: false, idx: 3, icon: "eye")
    static let airdrop = RCAction(id: "airdrop", name: "AirDrop", enabled: false, idx: 4, icon: "paperplane")
    static let checksum = RCAction(id: "checksum", name: "File Checksums", enabled: true, idx: 5, icon: "number.square")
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

    static let all: [RCAction] = [
        .copyPath, .deleteDirect, .hideFileDir, .unhideFileDir, .airdrop, .checksum,
        .compressZip, .compressSevenZip, .compressTarGzip, .extract, .compress,
        .compressZipSeparately, .compressSevenZipSeparately,
        .compressZipAndDelete, .compressSevenZipAndDelete,
        .compressZipSeparatelyAndDelete, .compressSevenZipSeparatelyAndDelete,
        .extractAndDelete, .autoExtract, .pgpEncrypt, .copyTo, .moveTo,
    ]
}

extension RCAction {
    /// 本地化显示名称
    var displayName: String {
        switch id {
        case Self.copyToID: return AppLocalization.localized("Copy To")
        case Self.moveToID: return AppLocalization.localized("Move To")
        case "copy-path": return AppLocalization.localized("Copy Path")
        case "delete-direct": return AppLocalization.localized("Delete Direct")
        case "hide": return AppLocalization.localized("Hide")
        case "unhide": return AppLocalization.localized("Unhide")
        case "airdrop": return AppLocalization.localized("AirDrop")
        case "checksum": return AppLocalization.localized("File Checksums")
        case Self.pgpEncryptID: return AppLocalization.localized("Sign/Encrypt with PGP…")
        case "compress-zip": return AppLocalization.localized("Compress to ZIP")
        case "compress-7z": return AppLocalization.localized("Compress to 7Z")
        case "compress-zip-separately": return AppLocalization.localized("Compress to Separate ZIPs")
        case "compress-7z-separately": return AppLocalization.localized("Compress to Separate 7Zs")
        case "compress-zip-and-delete": return AppLocalization.localized("Compress to ZIP and Delete Originals")
        case "compress-7z-and-delete": return AppLocalization.localized("Compress to 7Z and Delete Originals")
        case "compress-zip-separately-and-delete": return AppLocalization.localized("Compress to Separate ZIPs and Delete Originals")
        case "compress-7z-separately-and-delete": return AppLocalization.localized("Compress to Separate 7Zs and Delete Originals")
        case "compress": return AppLocalization.localized("Compress…")
        case "compress-targz": return AppLocalization.localized("Compress to TAR.GZ")
        case "extract": return AppLocalization.localized("Extract Here")
        case "auto-extract": return AppLocalization.localized("Auto Extract")
        case "extract-and-delete": return AppLocalization.localized("Extract and Delete Archive")
        case "compress-zip-encrypted": return AppLocalization.localized("Compress to Encrypted ZIP…")
        case "compress-7z-encrypted": return AppLocalization.localized("Compress to Encrypted 7Z…")
        default: return name
        }
    }
}
