import AppKit
import Testing
@testable import Cat

@MainActor
struct MenuPerformanceTests {
    @Test func selectionIsReadOnlyWhenNeededAndOncePerMenu() {
        var reads = 0
        func selection() -> [URL] {
            reads += 1
            return [URL(fileURLWithPath: "/a.zip", isDirectory: false)]
        }
        for trigger in [MenuTrigger.contextualContainer, .contextualSidebar] {
            let visibility = FinderActionTargets.Visibility(trigger: trigger, selection: selection)
            for action in RCAction.all { _ = visibility.visible(action.id) }
        }
        let items = FinderActionTargets.Visibility(trigger: .contextualItems, selection: selection)
        #expect(items.visible(RCAction.copyPathID))
        #expect(reads == 0)
        for id in RCAction.archiveExtractionIDs { #expect(items.visible(id)) }
        #expect(items.visible(RCAction.pgpEncryptID))
        #expect(items.visible(RCAction.deleteDirectID))
        #expect(reads == 1)

        let toolbar = FinderActionTargets.Visibility(trigger: .toolbar, selection: selection)
        #expect(!toolbar.visible(RCAction.checksumID))
        #expect(reads == 1)
        #expect(toolbar.visible(RCAction.airDropID))
        #expect(toolbar.visible(RCAction.deleteDirectID))
        #expect(reads == 2)
    }

    @Test func slowIconLookupDoesNotBlockOrRunTwice() async throws {
        let cache = MenuIconCache<String>()
        let gate = DispatchSemaphore(value: 0)
        let first = cache.image(for: "app") {
            #expect(!Thread.isMainThread)
            #expect(gate.wait(timeout: .now() + 5) == .success)
            return NSImage(size: NSSize(width: 18, height: 18))
        }
        #expect(first == nil)
        func lookup() -> NSImage? {
            cache.image(for: "app") {
                Issue.record("A pending or cached icon should not load again")
                return nil
            }
        }
        #expect(lookup() == nil)
        gate.signal()
        for _ in 0..<200 where lookup() == nil { try await Task.sleep(for: .milliseconds(5)) }
        let ready = try #require(lookup())
        #expect(ready === lookup())
    }
}
