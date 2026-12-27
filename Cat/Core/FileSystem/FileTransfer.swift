import Darwin
import Foundation

nonisolated extension FileActionWorker {
    @concurrent
    static func transfer(_ inputs: [Target], to destination: URL, move: Bool) async -> [Failure] {
        let fm = FileManager.default
        var failures: [Failure] = []
        for input in inputs {
            let source = input.url
            do {
                try Task.checkCancellation()
                guard !input.isProtected else { throw CocoaError(.fileWriteNoPermission) }
                let attributes = try fm.attributesOfItem(atPath: source.path)
                let directory = attributes[.type] as? FileAttributeType == .typeDirectory
                if directory {
                    var relation: FileManager.URLRelationship = .other
                    try fm.getRelationship(&relation, ofDirectoryAt: source.resolvingSymlinksInPath(), toItemAt: destination)
                    guard relation == .other else { throw CocoaError(.fileWriteInvalidFileName) }
                }
                if move && input.directory.path == destination.path { continue }
                if move {
                    do {
                        try renameExclusively(source, directory: directory, into: destination)
                    } catch let error as POSIXError where error.code == .EXDEV {
                        try moveAcrossVolumes(source, directory: directory, into: destination)
                    }
                } else {
                    _ = try withAvailableName(source, directory: directory, in: destination) {
                        try fm.copyItem(at: source, to: $0)
                    }
                }
            } catch {
                failures.append(Failure(url: source, message: error.localizedDescription))
            }
        }
        return failures
    }

    /// FileManager.moveItem can overwrite another concurrent move between
    /// checking availability and renaming. Reserve the name in the rename itself.
    private static func renameExclusively(_ source: URL, directory: Bool, into destination: URL) throws {
        _ = try withAvailableName(source, directory: directory, in: destination) { output in
            guard renamex_np(source.path, output.path, UInt32(RENAME_EXCL)) == 0 else {
                let code = errno
                if code == EEXIST { throw CocoaError(.fileWriteFileExists) }
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }
    }

    /// Copy into a private directory on the destination volume, publish with
    /// an exclusive rename, then remove only sources unchanged since the copy began.
    static func moveAcrossVolumes(_ source: URL, directory: Bool, into destination: URL) throws {
        let fm = FileManager.default
        let snapshot = try FileDeletionSnapshot([source])
        let staging = destination.appendingPathComponent(".cat-move-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let copy = staging.appendingPathComponent(source.lastPathComponent, isDirectory: directory)
        try fm.copyItem(at: source, to: copy)
        try renameExclusively(copy, directory: directory, into: destination)
        try snapshot.removeUnchanged()
    }

    /// Retry only a name collision. The operation must refuse to replace an existing item.
    static func withAvailableName(_ source: URL, directory: Bool, in parent: URL,
                                  perform: (URL) throws -> Void) throws -> URL {
        let hasExtension = !directory && !source.pathExtension.isEmpty
        let stem = hasExtension ? source.deletingPathExtension().lastPathComponent : source.lastPathComponent
        let ext = hasExtension ? "." + source.pathExtension : ""
        for index in 1...10_000 {
            try Task.checkCancellation()
            let name = index == 1 ? source.lastPathComponent : "\(stem) (\(index))\(ext)"
            let output = parent.appendingPathComponent(name, isDirectory: directory)
            do {
                try perform(output)
                return output
            } catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
