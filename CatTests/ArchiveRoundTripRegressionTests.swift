import Foundation
import Testing
@testable import Cat

@Suite(.serialized)
struct ArchiveRoundTripRegressionTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private let payload = Data("resource-bytes".utf8)

    private func fork(_ file: URL) -> URL {
        file.appendingPathComponent("..namedfork/rsrc")
    }

    @Test(arguments: [ArchiveOperation.zip, .sevenZip, .tarGzip], [Data(), Data("body".utf8)])
    func compressionKeepsWholeSelectionIfResourceForkCannotBeVerified(operation: ArchiveOperation, body: Data) async throws {
        let root = try temporaryDirectory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let directory = root.appendingPathComponent("folder", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("sample.bin")
        let other = root.appendingPathComponent("other.txt")
        try body.write(to: file)
        try payload.write(to: fork(file))
        try Data("keep".utf8).write(to: other)
        do {
            _ = try await ArchiveService.perform(.init(operation: operation, urls: [directory, other],
                                                       deletesSourcesAfterSuccess: true))
            Issue.record("Unverified resource forks must prevent deletion")
        } catch ArchiveError.sourceDeletionFailed(let output, _) {
            #expect(fm.fileExists(atPath: output.path))
        }
        #expect(try Data(contentsOf: file) == body)
        #expect(try Data(contentsOf: fork(file)) == payload)
        #expect(try Data(contentsOf: other) == Data("keep".utf8))
    }

    @Test(arguments: [Data(), Data("body".utf8)], [[], ["--no-xattrs", "--mac-metadata"], ["--no-mac-metadata"]])
    func extractionKeepsArchiveWhenResourceForkIsOmitted(body: Data, flags: [String]) async throws {
        let root = try temporaryDirectory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("source")
        try body.write(to: file)
        try payload.write(to: fork(file))
        let archive: URL
        if flags.isEmpty {
            archive = try await ArchiveService.perform(.init(operation: .tarGzip, urls: [file]))
        } else {
            // Test AppleDouble and PAX extended attributes independently.
            archive = root.appendingPathComponent("fixture.tar.gz")
            try ArchiveService.run(executable: URL(fileURLWithPath: "/usr/bin/tar"),
                                   arguments: ["-czf", archive.path, "--format", "pax"] + flags + ["--", "./source"],
                                   directory: root, password: nil, progress: ArchiveProgress())
        }
        let original = try Data(contentsOf: archive)
        try fm.removeItem(at: file)
        do {
            _ = try await ArchiveService.perform(.init(operation: .extractAndDelete, urls: [archive]))
            Issue.record("An unrestored fork must prevent archive deletion")
        } catch ArchiveError.sourceDeletionFailed(let output, let detail) {
            #expect(detail == ArchiveSourceSnapshot.Failure.incompleteExtraction.localizedDescription)
            #expect(try Data(contentsOf: output.appendingPathComponent("source")) == body)
        }
        #expect(try Data(contentsOf: archive) == original)
        let control = root.appendingPathComponent("control", isDirectory: true)
        try fm.createDirectory(at: control, withIntermediateDirectories: false)
        try ArchiveService.run(executable: URL(fileURLWithPath: "/usr/bin/tar"),
                               arguments: ["-xf", archive.path, "-C", control.path, "--mac-metadata", "--xattrs"],
                               directory: root, password: nil, progress: ArchiveProgress())
        #expect(try Data(contentsOf: fork(control.appendingPathComponent("source"))) == payload)
    }

    @Test(arguments: [ArchiveOperation.zip, .sevenZip])
    func deletingHardLinksAccountsForEachUnlink(operation: ArchiveOperation) async throws {
        let root = try temporaryDirectory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let first = folder.appendingPathComponent("first")
        let second = folder.appendingPathComponent("second")
        let kept = root.appendingPathComponent("outside")
        try payload.write(to: first)
        try fm.linkItem(at: first, to: second)
        try fm.linkItem(at: first, to: kept)
        let archive = try await ArchiveService.perform(.init(operation: operation, urls: [folder],
                                                             deletesSourcesAfterSuccess: true))
        #expect(!fm.fileExists(atPath: folder.path))
        #expect(try Data(contentsOf: kept) == payload)
        let output = try await ArchiveService.perform(.init(operation: .extract, urls: [archive]))
        for name in ["first", "second"] {
            #expect(try Data(contentsOf: output.appendingPathComponent("files/" + name)) == payload)
        }
    }

    @Test(arguments: EncryptedRARFixtures.archives.keys.filter { $0.contains("rar5") }.sorted())
    func rar5EmptyLinkFieldsAllowPreviewAndExtraction(name: String) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent(name)
        try #require(EncryptedRARFixtures.archives[name]).write(to: archive)
        let entries = try await ArchiveBrowserService.list(archive, password: "password")
        let entry = try #require(entries.first { $0.name == "a.txt" })
        #expect(entry.canPreview && entry.canExtract)
        let expected = Data("This is from a.txt".utf8)
        #expect(try await ArchiveBrowserService.preview(archive, entry: entry, password: "password") == expected)
        let output = root.appendingPathComponent(entry.name)
        try await ArchiveDragExtraction.extract(archive, entry: entry, to: output, password: "password")
        #expect(try Data(contentsOf: output) == expected)
    }

    @Test(arguments: ["Symbolic Link = target", "Hard Link = target", "Attributes = A lrwxr-xr-x"])
    func sevenZipLinkTargetsRemainUnavailable(field: String) throws {
        let listing = "Path = link\nSize = 0\n" + field + "\n"
        let entry = try #require(try ArchiveBrowserService.parseSevenZipListing(listing).first)
        #expect(!entry.canPreview && !entry.canExtract)
    }

    @Test func zipPreviewAndSelectionPreserveComposedAndDecomposedNames() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        // Python zipfile keeps the original UTF-8 bytes. The first three
        // filenames are NFC, résumé is NFD, and the last file is empty.
        let fixture = """
        UEsDBBQAAAgAAAAAIQCSvxA+CQAAAAkAAAAJAAAAY2Fmw6kudHh0Y2Fmw6kudHh0UEsDBBQAAAgAAAAAIQDxzo+aCgAAAAoAAAAKAAAA
        7ZWc6riALnR4dO2VnOq4gC50eHRQSwMEFAAACAAAAAAhAB1ATLIKAAAACgAAAAoAAADDsW/DsW8udHh0w7Fvw7FvLnR4dFBLAwQUAAA
        IAAAAACEACDCNUAwAAAAMAAAADgAAAHJlzIFzdW1lzIEudHh0csOpc3Vtw6kudHh0UEsDBBQAAAgAAAAAIQAAAAAAAAAAAAAAAAAHAAAA
        56m6LnR4dFBLAQIUAxQAAAgAAAAAIQCSvxA+CQAAAAkAAAAJAAAAAAAAAAAAAACAAQAAAABjYWbDqS50eHRQSwECFAMUAAAIAAAAACEA
        8c6PmgoAAAAKAAAACgAAAAAAAAAAAAAAgAEwAAAA7ZWc6riALnR4dFBLAQIUAxQAAAgAAAAAIQAdQEyyCgAAAAoAAAAKAAAAAAAAAAAA
        AACAAWIAAADDsW/DsW8udHh0UEsBAhQDFAAACAAAAAAhAAgwjVAMAAAADAAAAA4AAAAAAAAAAAAAAIABlAAAAHJlzIFzdW1lzIEudHh0
        UEsBAhQDFAAACAAAAAAhAAAAAAAAAAAAAAAAAAcAAAAAAAAAAAAAAIABzAAAAOepui50eHRQSwUGAAAAAAUABQAYAQAA8QAAAAAA
        """
        let archive = root.appendingPathComponent("fixture.zip")
        try #require(Data(base64Encoded: fixture, options: .ignoreUnknownCharacters)).write(to: archive)
        let entries = try await ArchiveBrowserService.list(archive)
        let names = ["café.txt", "한글.txt", "ñoño.txt", "résumé.txt", "空.txt"]
        #expect(Set(entries.map(\.name)) == Set(names))
        let outputs = try await ArchiveDragExtraction.extract(archive, selection: entries, into: root, password: nil)
        for name in names {
            let expected = name == "空.txt" ? Data() : Data(name.utf8)
            let entry = try #require(entries.first { $0.name == name })
            #expect(try await ArchiveBrowserService.preview(archive, entry: entry) == expected)
            let output = try #require(outputs.first { $0.lastPathComponent == name })
            #expect(try Data(contentsOf: output) == expected)
        }
    }

    @Test func mixedZipMethodsStillPreviewAndExtractDeflate64() async throws {
        let root = try temporaryDirectory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        // 7zz with Deflate for a.txt, then Deflate64 for the NFC café.txt.
        // Both contain "hello" repeated 1,000 times.
        let fixture = """
        UEsDBBQAAAAIADCIm13WqsWSHwAAAIgTAAAFAAAAYS50eHTtxKENAAAIA7BrSRBL+N9xxVwrupOcJEmSJEmSpGoPUEsDBBUAAAgJ
        ADCIm13WqsWSKwAAAIgTAAAJAAAAY2Fmw6kudHh05cShDQAACAOwa0kQS/jf8cVMK7qTHB8fHx8fHx8fHx8fHx8fHx8fH1+7B1BL
        AQI/AxQAAAAIADCIm13WqsWSHwAAAIgTAAAFACQAAAAAAAAAIICkgQAAAABhLnR4dAoAIAAAAAAAAQAYAJx0/Nzgld0BAAAAAAAA
        AAAAAAAAAAAAAFBLAQI/AxUAAAgJADCIm13WqsWSKwAAAIgTAAAJACQAAAAAAAAAIICkgUIAAABjYWbDqS50eHQKACAAAAAAAAEA
        GABqNP/c4JXdAQAAAAAAAAAAAAAAAAAAAABQSwUGAAAAAAIAAgCyAAAAlAAAAAAA
        """
        let archive = root.appendingPathComponent("deflate64.zip")
        try #require(Data(base64Encoded: fixture, options: .ignoreUnknownCharacters)).write(to: archive)
        let contents = Data(String(repeating: "hello", count: 1_000).utf8)
        let entries = try await ArchiveBrowserService.list(archive)
        let entry = try #require(entries.first { $0.name == "café.txt" })
        #expect(try await ArchiveBrowserService.preview(archive, entry: entry) == contents)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: false)
        _ = try await ArchiveDragExtraction.extract(archive, selection: entries, into: out, password: nil)
        #expect(try Data(contentsOf: out.appendingPathComponent("a.txt")) == contents)
        #expect(try Data(contentsOf: out.appendingPathComponent("café.txt")) == contents)
    }

    @Test(arguments: [8 * 1_048_576 - 1, 8 * 1_048_576])
    func unicodeZipNamesAreFlaggedAsUTF8AcrossFastPathThreshold(size: Int) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("测试文件.txt")
        let contents = Data(repeating: 0x61, count: size)
        try contents.write(to: source)
        let request = ArchiveRequest(operation: .zip, urls: [source])
        #expect(!ArchiveService.shouldUseParallelZIP(request, settings: .init()))
        let archive = try await ArchiveService.perform(request)
        let bytes = try Data(contentsOf: archive)
        // Bit 11 in both general-purpose flag fields signals a UTF-8 name.
        let central = try #require(bytes.range(of: Data([0x50, 0x4b, 0x01, 0x02]), options: .backwards))
        #expect(bytes[7] & 0x08 != 0)
        #expect(bytes[central.lowerBound + 9] & 0x08 != 0)
        let entry = try #require(try SystemArchiveReader.list(archive).first)
        #expect(entry.name == source.lastPathComponent)
        #expect(try SystemArchiveReader.read(archive, entry: entry, limit: size) == contents)
    }
}
