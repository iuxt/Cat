import Foundation
import OSLog

nonisolated enum LogExporter {
    @concurrent
    static func data() async throws -> Data {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(at: store.position(date: Date().addingTimeInterval(-86_400)))
        var lines = ["Cat \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")",
                     ProcessInfo.processInfo.operatingSystemVersionString]
        for case let entry as OSLogEntryLog in entries {
            lines.append("\(entry.date) [\(entry.subsystem)/\(entry.category)] \(entry.composedMessage)")
            if lines.count >= 10_000 { break }
        }
        return Data(lines.joined(separator: "\n").utf8)
    }
}
