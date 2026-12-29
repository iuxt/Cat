import Foundation
import Testing
@testable import Cat

struct ArchiveEditorTests {
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cat-edit-test-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func inspect(_ url: URL) async throws -> (ArchiveEditor, [ArchiveEntry]) {
        let listed = try await ArchiveReader.list(url)
        let check = await ArchiveEditor.inspect(url, listed: listed, stamp: try ArchiveEditor.Stamp(url), encoding: .automatic)
        return (try #require(check.editor), try ArchiveEntry.directoryEntries(check.entries))
    }

    @Test(arguments: [ArchiveOperation.zip, .sevenZip])
    func editRoundTrip(operation: ArchiveOperation) async throws {
        let base = try root()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: base) }
        let folder = base.appendingPathComponent("照片")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("one".utf8).write(to: folder.appendingPathComponent("*.txt"))
        try Data("two".utf8).write(to: folder.appendingPathComponent("keep.txt"))
        let url = try await ArchiveService.perform(.init(operation: operation, urls: [folder]))
        let (editor, list) = try await inspect(url)
        let before = try Data(contentsOf: url)
        let star = try #require(list.first { $0.name == "*.txt" })
        if operation == .zip { #expect(star.packedSize != nil) }
        try await editor.apply(.delete([star]), backup: true)
        let backup = base.appendingPathComponent("照片 (Backup)." + url.pathExtension)
        #expect(try Data(contentsOf: backup) == before)
        let (next, remaining) = try await inspect(url)
        #expect(remaining.map(\.name).sorted() == ["keep.txt", "照片"])
        let parent = try #require(remaining.first { $0.isDirectory })
        try await next.apply(.rename(parent, "旅行"), backup: false)
        let (renamed, contents) = try await inspect(url)
        let keep = try #require(contents.first { $0.normalizedPath == "旅行/keep.txt" })
        let other = base.appendingPathComponent("other.txt")
        try Data("new".utf8).write(to: other)
        try await renamed.apply(.replace(keep, other), backup: false)
        #expect(try await ArchiveBrowserService.preview(url, entry: keep) == Data("new".utf8))
        let (replaced, _) = try await inspect(url)
        try await replaced.apply(.add([folder, other], to: "旅行"), backup: false)
        let (added, full) = try await inspect(url)
        #expect(full.contains { $0.normalizedPath == "旅行/照片/*.txt" })
        #expect(full.contains { $0.normalizedPath == "旅行/other.txt" })
        let top = try #require(full.first { $0.name == "旅行" })
        try await added.apply(.delete([top, keep]), backup: false)
        #expect(try await ArchiveReader.list(url).isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: base.path).allSatisfy { !$0.hasPrefix(".cat-edit") })
    }

    @Test func rejectsConflictsAndStaleEdits() async throws {
        let base = try root()
        defer { try? FileManager.default.removeItem(at: base) }
        let file = base.appendingPathComponent("notes.txt")
        try Data("file".utf8).write(to: file)
        let url = try await ArchiveService.perform(.init(operation: .zip, urls: [file]))
        let (editor, list) = try await inspect(url)
        let item = try #require(list.first)
        let bytes = try Data(contentsOf: url)
        await #expect(throws: ArchiveEditor.Failure.conflict) { try await editor.apply(.add([file], to: ""), backup: false) }
        await #expect(throws: ArchiveEditor.Failure.invalidName) { try await editor.apply(.rename(item, "../oops"), backup: false) }
        #expect(try Data(contentsOf: url) == bytes)
        try Data("external change".utf8).write(to: url, options: .atomic)
        await #expect(throws: ArchiveEditor.Failure.changed) { try await editor.apply(.delete([item]), backup: false) }
        #expect(try Data(contentsOf: url) == Data("external change".utf8))
    }

    @Test(arguments: [ArchiveOperation.encryptedZip, .encryptedSevenZip, .tarGzip])
    func readOnlyArchivesStillBrowse(operation: ArchiveOperation) async throws {
        let base = try root()
        defer { try? FileManager.default.removeItem(at: base) }
        let file = base.appendingPathComponent("notes.txt")
        try Data("file".utf8).write(to: file)
        let password = operation.isEncryptedCompression ? "example" : nil
        let url = try await ArchiveService.perform(.init(operation: operation, urls: [file]), password: password)
        let listed = try await ArchiveReader.list(url, password: password)
        let check = await ArchiveEditor.inspect(url, listed: listed, stamp: try ArchiveEditor.Stamp(url), encoding: .automatic)
        #expect(check.editor == nil)
        #expect(check.entries.first?.encrypted == operation.isEncryptedCompression)
    }
}

extension ArchiveEditorTests {
    @Test func finderZIPKeepsMatchingAppleDoubleMetadata() async throws {
        let base = try root()
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("photos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let image = folder.appendingPathComponent("IMG.jpg")
        try Data("photo".utf8).write(to: image)
        let url = base.appendingPathComponent("photos.zip")
        try ArchiveService.run(executable: URL(fileURLWithPath: "/usr/bin/ditto"),
                               arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, url.path],
                               directory: base, password: nil, progress: ArchiveProgress())
        let (editor, listed) = try await inspect(url)
        let original = try #require(listed.first { $0.name == "photos" })
        try await editor.apply(.rename(original, "images"), backup: false)
        let (next, renamed) = try await inspect(url)
        let file = try #require(renamed.first { $0.normalizedPath == "images/IMG.jpg" })
        try await next.apply(.rename(file, "one.jpg"), backup: false)
        let (final, moved) = try await inspect(url)
        let item = try #require(moved.first { $0.normalizedPath == "images/one.jpg" })
        let full = try ArchiveEditor.editListing(url, progress: ArchiveProgress())
        #expect(full.allSatisfy { !$0.path.contains("IMG.jpg") && !$0.path.contains("photos") })
        try await final.apply(.delete([item]), backup: false)
        let remaining = try ArchiveEditor.editListing(url, progress: ArchiveProgress())
        #expect(remaining.allSatisfy { $0.isDirectory })
    }

    @Test func folderSummaryMatchesWholePathComponents() async {
        let folder = ArchiveEntry(path: "root/src/", size: 0, isDirectory: true)
        let entries = [
            folder,
            ArchiveEntry(path: "./root/src/sub/", size: 0, isDirectory: true),
            ArchiveEntry(path: "root/src/sub/file.txt", size: 7, isDirectory: false),
            ArchiveEntry(path: "root/src2/file.txt", size: 11, isDirectory: false),
            ArchiveEntry(path: "other/src/file.txt", size: 13, isDirectory: false)
        ]
        let summary = await ArchiveItemSummary.calculate([folder], in: entries)
        #expect(summary.files == 1 && summary.folders == 2)
        #expect(summary.size == 7)
    }

    @Test func summaryDoesNotDoubleCountOrReportWholeSolidBlockAsOneFile() throws {
        let entries = try ArchiveReader.parseSevenZipListing("""
        Path = dir/one
        Size = 5
        Packed Size = 8
        Block = 0

        Path = dir/two
        Size = 7
        Packed Size = \u{20}
        Block = 0
        Encrypted = +
        """)
        let folder = ArchiveEntry(path: "dir/", size: 0, isDirectory: true)
        let summary = ArchiveItemSummary([folder, entries[0]], in: entries + [folder])
        #expect(summary.files == 2 && summary.folders == 1)
        #expect(summary.size == 12 && summary.encrypted)
        #expect(summary.packed == nil && summary.ratio == "—")
        #expect(entries[0].packedSize == nil)
    }
}
