import Foundation

nonisolated enum FinderActionTargets {
    /// One instance per menu. Only actions that depend on the selection ask
    /// Finder for URLs, and all extraction actions share the same suffix scan.
    final class Visibility {
        private let trigger: MenuTrigger
        private let selection: () -> [URL]
        private lazy var selected = trigger == .contextualItems || trigger == .toolbar ? selection() : []
        private lazy var filesOnly = !selected.contains(where: \.hasDirectoryPath)
        private lazy var archivesOnly = filesOnly && selected.allSatisfy { ArchiveFormat.suffix(for: $0) != nil }

        init(trigger: MenuTrigger, selection: @escaping () -> [URL]) {
            self.trigger = trigger
            self.selection = selection
        }

        func visible(_ id: String) -> Bool {
            var hasItems: Bool { trigger == .contextualItems && !selected.isEmpty }
            if RCAction.archiveIDs.contains(id) {
                return hasItems && (!RCAction.archiveExtractionIDs.contains(id) || archivesOnly)
            }
            switch id {
            case RCAction.moveToID, RCAction.copyToID, RCAction.checksumID: return hasItems
            case RCAction.pgpEncryptID: return hasItems && filesOnly
            case RCAction.airDropID: return !selected.isEmpty && filesOnly
            case RCAction.deleteDirectID: return canDelete(trigger: trigger, hasSelection: !selected.isEmpty)
            case RCAction.hideID, RCAction.unhideID: return canSetHidden(trigger: trigger)
            default: return true
            }
        }
    }

    static func visible(_ id: String, trigger: MenuTrigger, selected: [URL]) -> Bool {
        Visibility(trigger: trigger) { selected }.visible(id)
    }

    static func clipboardText(_ paths: [String], namesOnly: Bool = false, shellQuoted: Bool = false) -> String? {
        guard !paths.isEmpty else { return nil }
        let values = namesOnly ? paths.map { ($0 as NSString).lastPathComponent } : paths
        if shellQuoted {
            return values.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        }
        return values.joined(separator: "\n")
    }

    static func resolve(trigger: MenuTrigger, selected: [URL], container: URL?, actionID: String? = nil) -> [String] {
        // Finder can keep an unrelated window selection while targeting the sidebar.
        if trigger == .contextualContainer || trigger == .contextualSidebar
            || (trigger == .toolbar && selected.isEmpty && actionID == RCAction.copyPathID) {
            return container.map { [$0.path] } ?? []
        }
        return selected.map(\.path)
    }

    static func canDelete(trigger: MenuTrigger, hasSelection: Bool) -> Bool {
        hasSelection && (trigger == .contextualItems || trigger == .toolbar)
    }

    static func canSetHidden(trigger: MenuTrigger) -> Bool {
        trigger == .contextualItems || trigger == .contextualContainer
    }

    static func newFile(trigger: MenuTrigger, selected: [URL], container: URL?) -> [String] {
        let paths = resolve(trigger: trigger, selected: selected, container: container)
        return paths.isEmpty ? container.map { [$0.path] } ?? [] : paths
    }

    static func openApp(trigger: MenuTrigger, selected: [URL], container: URL?) -> [String] {
        let paths = resolve(trigger: trigger, selected: selected, container: container)
        if paths.isEmpty && trigger == .toolbar { return container.map { [$0.path] } ?? [] }
        return paths
    }
}
