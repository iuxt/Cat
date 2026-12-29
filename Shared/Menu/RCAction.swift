protocol RCBase: Hashable, Identifiable, Codable {
    var id: String { get }
}

struct RCAction: @MainActor RCBase {
    static func == (lhs: RCAction, rhs: RCAction) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var id: String

    var name: String
    var enabled = true
    var idx: Int
    var icon: String

    init(id: String, name: String, enabled: Bool = true, idx: Int, icon: String) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.idx = idx
        self.icon = icon
    }
}

/// Stable action identifiers used by both Finder menu filtering and the host.
extension RCAction {
    nonisolated static let copyPathID = "copy-path"
    nonisolated static let deleteDirectID = "delete-direct"
    nonisolated static let hideID = "hide"
    nonisolated static let unhideID = "unhide"
    nonisolated static let airDropID = "airdrop"
    nonisolated static let checksumID = "checksum"
    nonisolated static let pgpEncryptID = "pgp-encrypt"
    nonisolated static let archiveExtractionIDs: Set<String> = ["extract", "auto-extract", "extract-and-delete"]
    nonisolated static let archiveIDs: Set<String> = archiveExtractionIDs.union([
        "compress", "compress-zip", "compress-7z", "compress-targz",
        "compress-zip-separately", "compress-7z-separately",
        "compress-zip-and-delete", "compress-7z-and-delete",
        "compress-zip-separately-and-delete", "compress-7z-separately-and-delete",
        "compress-zip-encrypted", "compress-7z-encrypted",
    ])
    nonisolated static let destructiveArchiveIDs: Set<String> = [
        "compress-zip-and-delete", "compress-7z-and-delete", "compress-zip-separately-and-delete",
        "compress-7z-separately-and-delete", "extract-and-delete",
    ]
    var isArchive: Bool { Self.archiveIDs.contains(id) }

    nonisolated static let copyToID = "copy-to"
    nonisolated static let moveToID = "move-to"
}
