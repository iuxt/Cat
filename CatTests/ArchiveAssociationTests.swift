import AppKit
import Testing
import UniformTypeIdentifiers
@testable import Cat

struct ArchiveAssociationTests {
    @Test func builtApplicationDeclaresEveryAssociableArchiveType() throws {
        let documents = try #require(Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]])
        let viewerTypes = Set(documents.filter { $0["CFBundleTypeRole"] as? String == "Viewer" }
            .flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        #expect(Set(FileAssociationFormat.archives.map(\.typeID)).isSubset(of: viewerTypes))

        let imported = try #require(Bundle.main.infoDictionary?["UTImportedTypeDeclarations"] as? [[String: Any]])
        for format in FileAssociationFormat.archives where format.id != "ZIP" {
            let declaration = try #require(imported.first { $0["UTTypeIdentifier"] as? String == format.typeID })
            let parents = try #require(declaration["UTTypeConformsTo"] as? [String])
            #expect(parents.contains(UTType.data.identifier))
            #expect(parents.contains(UTType.archive.identifier))
            let tags = try #require(declaration["UTTypeTagSpecification"] as? [String: Any])
            #expect((tags["public.filename-extension"] as? [String])?.contains(format.id.lowercased()) == true)
        }
    }

    @MainActor
    @Test func rarAssociationUsesTheEffectiveRegularFileType() async throws {
        let format = try #require(FileAssociationFormat.archives.first { $0.id == "RAR" })
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: folder) }
        let bundleID = try #require(Bundle.main.bundleIdentifier)
        let declared = try #require(UTType(format.typeID))
        let workspace = NSWorkspace.shared
        let registered = workspace.urlsForApplications(toOpen: declared).contains { Bundle(url: $0)?.bundleIdentifier == bundleID }
        for (name, data) in EncryptedRARFixtures.archives {
            let file = folder.appendingPathComponent(name)
            try data.write(to: file)
            let type = try #require(file.resourceValues(forKeys: [.contentTypeKey]).contentType)
            // An older installed Cat can own the system declaration even while
            // this test host's Info.plist already contains the corrected type.
            if type.isDynamic {
                #expect(!declared.conforms(to: .data))
                #expect(format.contentTypes.isEmpty)
                #expect(await FileAssociationFormat.associatedFormats([format], bundleID: bundleID).isEmpty)
                continue
            }
            #expect(format.contentTypes == [type])
            if registered, type == declared {
                let candidates = workspace.urlsForApplications(toOpen: file)
                #expect(candidates.contains { Bundle(url: $0)?.bundleIdentifier == bundleID })
            }
        }
    }

    @Test func pgpAssociationUsesTheSameTypeAsTheDocumentHandler() throws {
        let documents = try #require(Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]])
        let types = try #require(documents.first { ($0["LSItemContentTypes"] as? [String])?.contains(PGPEncryptedFile.typeID) == true })
        #expect(types["CFBundleTypeRole"] as? String == "Viewer")
        #expect(FileAssociationFormat.pgp.map(\.typeID) == [PGPEncryptedFile.typeID])

        let imported = try #require(Bundle.main.infoDictionary?["UTImportedTypeDeclarations"] as? [[String: Any]])
        let declared = try #require(imported.first { $0["UTTypeIdentifier"] as? String == PGPEncryptedFile.typeID })
        let tags = try #require(declared["UTTypeTagSpecification"] as? [String: Any])
        let extensions = try #require(tags["public.filename-extension"] as? [String])
        #expect(Set(extensions) == PGPEncryptedFile.extensions)
    }
}
