import AppKit
import Synchronization

/// Finder menu callbacks can run on a different queue from message delivery.
final class FinderConnection: Sendable {
    private let messager: Messager
    private let session = Mutex(FinderMenuSession())
    private let pendingAcks = Mutex(PendingClickAcks())

    var cachedMenuConfig: MenuConfigPayload? { session.withLock { $0.config } }
    var menuTooLarge: Bool { session.withLock { $0.tooLarge } }
    var isHostAppRunning: Bool { session.withLock { $0.activity.isActive() } }

    init(messager: Messager) {
        self.messager = messager
    }

    func actionTag(_ id: String, trigger: MenuTrigger, destinationID: String? = nil) -> Int {
        session.withLock { $0.tag(for: .init(id: id, trigger: trigger, destinationID: destinationID)) }
    }

    func action(for tag: Int) -> FinderMenuSession.Action? {
        session.withLock { $0.action(for: tag) }
    }

    func start(onConfig: @escaping (MenuConfigPayload) -> Void) {
        messager.onMainMessage(.menuConfig) { [weak self] data in
            guard let self, let config: MenuConfigPayload = messager.decode(data) else { return }
            if session.withLock({ $0.receive(config) }) { onConfig(config) }
        }
        messager.onMainMessage(.menuTooLarge) { [weak self] data in
            guard let self else { return }
            let version: Int? = messager.decode(data)
            session.withLock { $0.rejectOversizedMenu(version: version) }
        }
        messager.onMainMessage(.running) { [weak self] data in
            guard let self, messager.decode(data, as: RunningPayload.self) != nil else { return }
            session.withLock { $0.receiveHeartbeat() }
        }
        messager.onMainMessage(.quit) { [weak self] _ in
            self?.session.withLock { $0.disconnect() }
        }
        // 点击事件确认：主程序已收到 click，取消 ack 超时提示
        messager.onMainMessage(.actionAck) { [weak self] data in
            guard let id = self?.messager.decode(data, as: UUID.self) else { return }
            _ = self?.pendingAcks.withLock { $0.finish(id) }
        }
        messager.start()
        scheduleHeartbeat()
    }

    func requestMenuConfig() {
        messager.requestMenuConfig()
    }

    private func scheduleHeartbeat() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self else { return }
            messager.sendHeartbeat(menuVersion: session.withLock { $0.version })
            scheduleHeartbeat()
        }
    }

    /// 发送点击事件：离线先提示；在线则等待 ack，超时无响应再提示
    func sendClickEvent(_ event: ClickEventPayload) {
        guard isHostAppRunning else {
            Task { @MainActor in
                self.showAlert(
                    title: AppLocalization.localized("Cat is not running"),
                    message: AppLocalization.localized("This action requires Cat to be running. Please launch Cat and try again.")
                )
            }
            return
        }
        let id = UUID()
        // A fast host may acknowledge the click before sendClickEvent returns.
        pendingAcks.withLock { $0.begin(id) }
        switch messager.sendClickEvent(event, id: id) {
        case .queued:
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, pendingAcks.withLock({ $0.finish(id) }) else { return }
                showAlert(title: AppLocalization.localized("Cat did not respond"),
                          message: AppLocalization.localized("The operation may not have been executed. Please check that Cat is running."))
            }
        case .tooLarge:
            _ = pendingAcks.withLock { $0.finish(id) }
            Task { @MainActor in
                self.showAlert(title: AppLocalization.localized("Selection Too Large"),
                               message: AppLocalization.localized("Select fewer items and try again. No items were sent."))
            }
        case .unavailable:
            _ = pendingAcks.withLock { $0.finish(id) }
            Task { @MainActor in
                self.showAlert(title: AppLocalization.localized("Cat is not running"),
                               message: AppLocalization.localized("This action requires Cat to be running. Please launch Cat and try again."))
            }
        }
    }

    @MainActor private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: AppLocalization.localized("OK"))
        alert.runModal()
    }
}
