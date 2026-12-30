/// Menu versions belong to a single host connection. Keep the old snapshot
/// for offline actions, but accept a restarted host beginning at version one.
struct FinderMenuSession {
    // Finder returns the menu item's tag, but can drop representedObject.
    // Keep the original trigger even if Finder builds another menu before the click.
    struct Action: Hashable {
        let id: String
        let trigger: MenuTrigger
        let destinationID: String?
        var type: MenuItemType = .action
    }

    private var nextTag = 1
    private var tags: [Action: Int] = [:]
    private var actions: [Int: Action] = [:]

    mutating func tag(for action: Action) -> Int {
        if let existing = tags[action] { return existing }
        let tag = nextTag
        nextTag += 1
        tags[action] = tag
        actions[tag] = action
        return tag
    }

    func action(for tag: Int) -> Action? { actions[tag] }

    private mutating func replaceConfig(_ incoming: MenuConfigPayload?) {
        config = incoming
        // Never reuse a tag from an older configuration for a different action.
        tags.removeAll()
        actions.removeAll()
    }

    private(set) var activity = PeerActivity()
    private(set) var config: MenuConfigPayload?
    private(set) var tooLarge = false
    private(set) var version: Int?

    mutating func receive(_ incoming: MenuConfigPayload) -> Bool {
        receiveHeartbeat()
        if let version, incoming.version <= version { return false }
        version = incoming.version
        replaceConfig(incoming)
        tooLarge = false
        return true
    }

    mutating func receiveHeartbeat() {
        _ = activity.receive()
    }

    mutating func rejectOversizedMenu(version incoming: Int?) {
        receiveHeartbeat()
        if let version, let incoming, incoming <= version { return }
        replaceConfig(nil)
        tooLarge = true
        version = incoming
    }

    mutating func disconnect() {
        activity.disconnect()
        version = nil
    }
}
