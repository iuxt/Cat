import Foundation
import SwiftData
import Testing
@testable import Cat

@MainActor
struct MenuSynchronizationTests {
    private final class Channel: HostMessaging {
        var handlers: [ExtensionToMainAction: (Data?, Messager.Request?) -> Void] = [:]
        var starts = 0
        var menus: [(config: MenuConfigPayload, recipient: UUID?)] = []
        var running: [UUID] = []
        var acknowledgements: [Messager.Request] = []

        func onExtensionMessage(_ action: ExtensionToMainAction, handler: @escaping (Data?, Messager.Request?) -> Void) {
            handlers[action] = handler
        }
        func start() {
            #expect(handlers.count == 3)
            starts += 1
        }
        func sendActionAck(for request: Messager.Request) { acknowledgements.append(request) }
        func sendRunningNotification(to connectionID: UUID) { running.append(connectionID) }
        func sendMenuConfig(_ config: MenuConfigPayload, to connectionID: UUID?) {
            menus.append((config, connectionID))
        }
        func sendQuitNotification() {}
    }

    private func makeState() throws -> AppState {
        let container = try SharedDataManager.makeInMemoryContainer()
        let config = ConfigService(modelContext: ModelContext(container))
        let defaults = try AppPreferences(container: container)
        return AppState(configService: config, menuDefaults: defaults)
    }

    @Test func subscriptionsPrecedeStartupAndOnlyChangesBroadcast() throws {
        let state = try makeState()
        let channel = Channel()
        let host = HostConnection(state: state, messaging: channel) { _ in Issue.record("Unexpected click") }
        host.start()
        host.start()
        #expect(channel.starts == 1)
        let first = Messager.Request(id: UUID(), connectionID: UUID())
        let second = Messager.Request(id: UUID(), connectionID: UUID())
        channel.handlers[.requestConfig]?(nil, first)
        channel.handlers[.requestConfig]?(nil, second)
        #expect(channel.menus.map(\.recipient) == [first.connectionID, second.connectionID])
        let version = try #require(channel.menus.first?.config.version)
        #expect(channel.menus.last?.config.version == version)
        let current = try JSONEncoder().encode(version)
        channel.handlers[.heartbeat]?(current, second)
        channel.handlers[.heartbeat]?(nil, first) // Legacy extension.
        #expect(channel.running == [first.connectionID, second.connectionID, second.connectionID, first.connectionID])
        #expect(channel.menus.count == 2)

        state.addNewFile(NewFile(ext: "abc", name: "ABC", idx: 0))
        #expect(channel.menus.count == 3)
        let changed = try #require(channel.menus.last)
        #expect(changed.recipient == nil)
        #expect(changed.config.version > version)
        channel.handlers[.heartbeat]?(current, first)
        #expect(channel.menus.count == 4)
        #expect(channel.menus.last?.recipient == first.connectionID)
        #expect(channel.menus.last?.config.version == changed.config.version)
    }

    @Test func onlyDecodedClicksAreAcknowledgedToTheirSender() async throws {
        let state = try makeState()
        let channel = Channel()
        let request = Messager.Request(id: UUID(), connectionID: UUID())
        var received: [String] = []
        let host = HostConnection(state: state, messaging: channel) { event in
            #expect(channel.acknowledgements.first?.id == request.id)
            received.append(event.itemId)
        }
        host.start()
        channel.handlers[.click]?(Data(), request)
        #expect(channel.acknowledgements.isEmpty)
        let click = ClickEventPayload(itemId: "checksum", itemType: .action, target: ["/tmp/test"], trigger: .contextualItems)
        channel.handlers[.click]?(try JSONEncoder().encode(click), request)
        #expect(channel.acknowledgements.count == 1)
        #expect(channel.acknowledgements.first?.connectionID == request.connectionID)
        for _ in 0..<100 where received.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(received == ["checksum"])
    }

    @Test func finderClickNeedsOnlyTheTagFromTheOriginalMenu() {
        var session = FinderMenuSession()
        _ = session.receive(MenuConfigPayload(actions: [RCAction.pgpEncrypt, .copyPath].map { $0.toActionMenuItem() }))
        let pgp = FinderMenuSession.Action(id: RCAction.pgpEncryptID, trigger: .contextualItems, destinationID: nil)
        let item = FinderMenuSession.Action(id: "copy-path", trigger: .contextualItems, destinationID: nil)
        let toolbar = FinderMenuSession.Action(id: "copy-path", trigger: .toolbar, destinationID: nil)
        let pgpTag = session.tag(for: pgp)
        let itemTag = session.tag(for: item)
        let toolbarTag = session.tag(for: toolbar)
        #expect(session.action(for: pgpTag) == pgp)
        #expect(session.action(for: itemTag) == item)
        #expect(session.action(for: toolbarTag) == toolbar)
        #expect(session.tag(for: pgp) == pgpTag)
        #expect(session.action(for: 0) == nil)
    }

    @Test func interleavedMenusKeepTheOriginalItemTypeAndTarget() throws {
        var session = FinderMenuSession()
        let selected = [URL(fileURLWithPath: "/tmp/selection")]
        let folder = URL(fileURLWithPath: "/tmp/sidebar")
        let types: [MenuItemType] = [.app, .newFile, .commonDir]
        let sidebar = types.map { session.tag(for: .init(id: "shared", trigger: .contextualSidebar, destinationID: nil, type: $0)) }
        let items = types.map { session.tag(for: .init(id: "shared", trigger: .contextualItems, destinationID: nil, type: $0)) }
        #expect(Set(sidebar + items).count == 6)
        for (tags, expected) in [(sidebar, folder.path), (items, selected[0].path)] {
            for (tag, type) in zip(tags, types) {
                let action = try #require(session.action(for: tag))
                #expect(action.type == type)
                let paths = type == .app
                    ? FinderActionTargets.openApp(trigger: action.trigger, selected: selected, container: folder)
                    : FinderActionTargets.newFile(trigger: action.trigger, selected: selected, container: folder)
                #expect(paths == [expected])
            }
        }
        _ = session.receive(MenuConfigPayload(version: 2))
        #expect((sidebar + items).allSatisfy { session.action(for: $0) == nil })
    }

    @Test func transferTagsDistinguishDestinationsAndExpireWithTheMenu() {
        var session = FinderMenuSession()
        let move = RCAction.moveTo.toActionMenuItem()
        let folders = ["one", "two"].map { CommonDirMenuItem(id: $0, name: $0, icon: "folder") }
        _ = session.receive(MenuConfigPayload(actions: [move], commonDirs: folders))
        let destinations = [nil, "one", "two"].map {
            FinderMenuSession.Action(id: move.id, trigger: .contextualItems, destinationID: $0)
        }
        let tags = destinations.map { session.tag(for: $0) }
        #expect(tags.compactMap { session.action(for: $0) } == destinations)
        _ = session.receive(MenuConfigPayload(version: 2, actions: [move]))
        let newTag = session.tag(for: destinations[0])
        #expect(tags.allSatisfy { session.action(for: $0) == nil })
        session.rejectOversizedMenu(version: 3)
        #expect(session.action(for: newTag) == nil)
    }

    @Test func staleMenusAreIgnoredUntilTheNextConnection() {
        var session = FinderMenuSession()
        let first = session.receive(MenuConfigPayload(version: 7))
        let duplicate = session.receive(MenuConfigPayload(version: 7))
        let older = session.receive(MenuConfigPayload(version: 6))
        #expect(first && !duplicate && !older)
        #expect(session.activity.isActive())
        session.rejectOversizedMenu(version: 5)
        #expect(session.config?.version == 7)
        session.disconnect()
        #expect(!session.activity.isActive())
        #expect(session.config?.version == 7)
        #expect(session.version == nil)
        let restarted = session.receive(MenuConfigPayload(version: 1))
        #expect(restarted)
        #expect(session.config?.version == 1)
        session.rejectOversizedMenu(version: 2)
        #expect(session.tooLarge && session.config == nil)
        #expect(session.version == 2)
        let stale = session.receive(MenuConfigPayload(version: 1))
        #expect(!stale && session.tooLarge)
        let recovered = session.receive(MenuConfigPayload(version: 3))
        #expect(recovered && !session.tooLarge)
    }

    @Test func registryCoversEveryMenuActionAndLegacyShortcut() {
        let builtins = Set(RCAction.all.map(\.id))
        let legacy: Set<String> = [RCAction.compressEncryptedZip.id, RCAction.compressEncryptedSevenZip.id]
        #expect(Set(ActionRegistry.standard.commands.keys) == builtins.union(legacy))
        #expect(ActionRegistry.standard["unknown"] == nil)
    }
}
