import Foundation
import Testing
@testable import Cat

struct FileTransferTests {
    @Test func pathList() {
        #expect(FinderActionTargets.clipboardText([]) == nil)
        #expect(FinderActionTargets.clipboardText(["/a b", "/dir/文.txt"], namesOnly: true) == "a b\n文.txt")
        #expect(FinderActionTargets.clipboardText(["/a b", "/it's"], shellQuoted: true) == "'/a b' '/it'\\''s'")
        #expect(FinderActionTargets.clipboardText(["/a b", "/中文%"]) == "/a b\n/中文%")
    }

    @Test func toolbarCopyPathFallsBackToCurrentFolderWithoutEnablingDeletion() {
        let folder = URL(fileURLWithPath: "/tmp/work files", isDirectory: true)
        let file = folder.appendingPathComponent("report.txt")
        let empty = FinderActionTargets.resolve(trigger: .toolbar, selected: [], container: folder, actionID: "copy-path")
        #expect(FinderActionTargets.clipboardText(empty) == folder.path)
        #expect(FinderActionTargets.clipboardText(empty, namesOnly: true) == "work files")
        #expect(FinderActionTargets.resolve(trigger: .toolbar, selected: [file], container: folder,
                                            actionID: "copy-path") == [file.path])
        #expect(FinderActionTargets.resolve(trigger: .toolbar, selected: [], container: folder,
                                            actionID: "delete-direct").isEmpty)
        #expect(!FinderActionTargets.visible("delete-direct", trigger: .toolbar, selected: []))
    }

    @Test func concurrentMovesPreserveEverySameNamedFile() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let sources = ["a", "b"].map { root.appendingPathComponent($0, isDirectory: true) }
        for dir in sources { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
        let files = sources.map { $0.appendingPathComponent("same.txt") }
        let originals = [Data([1]), Data([2])]
        for round in 0..<100 {
            let dest = root.appendingPathComponent(String(round), isDirectory: true)
            try fm.createDirectory(at: dest, withIntermediateDirectories: false)
            for (data, file) in zip(originals, files) { try data.write(to: file, options: .withoutOverwriting) }
            let inputs = await FileActionWorker.inspect(files.map(\.path), checkProtection: true)
            async let a = FileActionWorker.transfer([inputs[0]], to: dest, move: true)
            async let b = FileActionWorker.transfer([inputs[1]], to: dest, move: true)
            let (first, second) = await (a, b)
            try #require(first.isEmpty && second.isEmpty)
            let results = try ["same.txt", "same (2).txt"].map { try Data(contentsOf: dest.appendingPathComponent($0)) }
            #expect(Set(results) == Set(originals))
            #expect(files.allSatisfy { !fm.fileExists(atPath: $0.path) })
        }
    }

    @Test func crossVolumeFallbackPublishesWithoutReplacingAndPreservesOnFailure() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dest = root.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let existing = dest.appendingPathComponent("bundle")
        try Data([0]).write(to: existing)
        let folder = root.appendingPathComponent("bundle", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("one")
        try Data([1]).write(to: file)
        try fm.linkItem(at: file, to: folder.appendingPathComponent("two"))
        #expect(throws: (any Error).self) {
            try FileActionWorker.moveAcrossVolumes(folder, directory: true, into: existing)
        }
        #expect(try Data(contentsOf: file) == Data([1]))
        try FileActionWorker.moveAcrossVolumes(folder, directory: true, into: dest)
        #expect(!fm.fileExists(atPath: folder.path))
        #expect(try Data(contentsOf: existing) == Data([0]))
        #expect(try fm.contentsOfDirectory(atPath: dest.path).sorted() == ["bundle", "bundle (2)"])
        for name in ["one", "two"] {
            #expect(try Data(contentsOf: dest.appendingPathComponent("bundle (2)/" + name)) == Data([1]))
        }
    }

    @Test func copyAndMove() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let target = root.appendingPathComponent("target")
        let folder = root.appendingPathComponent("files")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = root.appendingPathComponent("a.txt")
        try Data([1]).write(to: file)
        try Data([2]).write(to: target.appendingPathComponent("a.txt"))
        let paths = [file.path, folder.path]
        let inputs = await FileActionWorker.inspect(paths, checkProtection: true)
        #expect(await FileActionWorker.transfer(inputs, to: target, move: false).isEmpty)
        #expect(try Data(contentsOf: target.appendingPathComponent("a (2).txt")) == Data([1]))
        #expect(try Data(contentsOf: target.appendingPathComponent("a.txt")) == Data([2]))
        #expect(await FileActionWorker.transfer([inputs[1]], to: folder, move: false).count == 1)
        #expect(await FileActionWorker.transfer(inputs, to: target, move: true).isEmpty)
        #expect(paths.allSatisfy { !fm.fileExists(atPath: $0) })
        #expect(fm.fileExists(atPath: target.appendingPathComponent("files (2)").path))
        #expect(try Data(contentsOf: target.appendingPathComponent("a (3).txt")) == Data([1]))
    }
}
