//
//  Messager.swift
//  Cat
//
//  进程间通信（IPC）管理器
//  Authenticated local stream + Codable protocol
//

import Foundation
import OSLog
import AppKit

// MARK: - Logger

/// Logger for Messager operations
private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Cat",
    category: "Messager"
)

// MARK: - 消息管理器

/// 消息管理器 - 处理主程序和 Extension 之间的通信
final class Messager: @unchecked Sendable {
    struct Request {
        let id: UUID
        let connectionID: UUID
    }

    private typealias Handler = (Data?, Request?) -> Void
    static let shared = Messager()

    // 消息处理器存储
    // Registration and dispatch use the main queue; the lock also protects lifecycle changes.
    // Swift 6 严格并发下用锁保护，避免数据竞争（原 nonisolated(unsafe) 无同步）。
    private let handlersLock = NSLock()
    nonisolated(unsafe) private var mainToExtensionHandlers: [MainToExtensionAction: Handler] = [:]
    nonisolated(unsafe) private var extensionToMainHandlers: [ExtensionToMainAction: Handler] = [:]

    private let isExtension: Bool
    private let inbox: IPCInbox
    // A disabled test host must be distinguishable from a failed production startup.
    private var transportStartup: Result<LocalIPCTransport, Error>?
    var didAttemptTransportStartup: Bool { transportStartup != nil }
    private var transport: LocalIPCTransport? { try? transportStartup?.get() }

    private init() {
        isExtension = Bundle.main.bundleIdentifier?.hasSuffix(".FinderSyncExt") == true
        inbox = IPCInbox(direction: isExtension ? .mainToExtension : .extensionToMain)
    }

    /// Register handlers before accepting any peer messages.
    func start() {
        guard !didAttemptTransportStartup else { return }
        guard ProcessInfo.processInfo.environment["CAT_TESTING"] != "1" else { return }
        do {
            let transport = try LocalIPCTransport(isExtension: isExtension, receive: { [weak self] data, connectionID in
                DispatchQueue.main.async { self?.receiveVerifiedFrame(data, from: connectionID) }
            }, connected: { [weak self] in
                DispatchQueue.main.async {
                    guard let self else { return }
                    // The extension initiates the handshake once per connection.
                    if self.isExtension { self.requestMenuConfig() }
                }
            }, disconnected: { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.isExtension else { return }
                    self.handlersLock.lock()
                    let offline = self.mainToExtensionHandlers[.quit]
                    self.handlersLock.unlock()
                    offline?(nil, nil)
                }
            })
            transportStartup = .success(transport)
            transport.start()
        } catch {
            transportStartup = .failure(error)
            logger.error("Cannot start authenticated IPC: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 主程序发送消息给 Extension
    func sendToExtension<T: Codable>(_ action: MainToExtensionAction, data: T? = nil) {
        guard !isExtension else { return }
        send(direction: .mainToExtension, action: action.rawValue, data: data)
    }

    /// Extension 发送消息给主程序
    func sendToMain<T: Codable>(_ action: ExtensionToMainAction, data: T? = nil) {
        guard isExtension else { return }
        send(direction: .extensionToMain, action: action.rawValue, data: data)
    }

    @discardableResult
    private func send<T: Encodable>(direction: IPCDirection, action: String, data: T?,
                                    id: UUID = UUID(), to connectionID: UUID? = nil) -> LocalIPCTransport.SendResult {
        do {
            let payload = try data.map { try JSONEncoder().encode($0) }
            let frame = IPCEnvelope(id: id, direction: direction, action: action, payload: payload)
            return transport?.send(try JSONEncoder().encode(frame), to: connectionID) ?? .unavailable
        } catch {
            logger.error("Failed to encode IPC message: \(error.localizedDescription, privacy: .public)")
            return .unavailable
        }
    }

    // MARK: - 注册处理器

    /// Extension 注册主程序消息处理器
    func onMainMessage(_ action: MainToExtensionAction, handler: @escaping (Data?) -> Void) {
        handlersLock.lock()
        mainToExtensionHandlers[action] = { payload, _ in handler(payload) }
        handlersLock.unlock()
    }

    /// 主程序注册 Extension 消息处理器
    func onExtensionMessage(_ action: ExtensionToMainAction, handler: @escaping (Data?, Request?) -> Void) {
        handlersLock.lock()
        extensionToMainHandlers[action] = handler
        handlersLock.unlock()
    }

    // Called exclusively by the transport after kernel peer identity and code
    // signature validation. No notification observer or public selector exists.
    private func receiveVerifiedFrame(_ data: Data, from connectionID: UUID) {
        do {
            let frame = try inbox.decode(data)
            handlersLock.lock()
            let handler: Handler?
            if isExtension, let action = MainToExtensionAction(rawValue: frame.action) {
                handler = mainToExtensionHandlers[action]
            } else if !isExtension, let action = ExtensionToMainAction(rawValue: frame.action) {
                handler = extensionToMainHandlers[action]
            } else {
                handler = nil
            }
            handlersLock.unlock()
            handler?(frame.payload, Request(id: frame.id, connectionID: connectionID))
        } catch {
            logger.warning("Rejected IPC frame: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - 便捷方法

    /// 主程序发送菜单配置给 Extension
    func sendMenuConfig(_ config: MenuConfigPayload, to connectionID: UUID?) {
        guard !isExtension else { return }
        if send(direction: .mainToExtension, action: MainToExtensionAction.menuConfig.rawValue, data: config, to: connectionID) == .tooLarge {
            send(direction: .mainToExtension, action: MainToExtensionAction.menuTooLarge.rawValue,
                 data: config.version, to: connectionID)
        }
    }

    /// 发送主程序启动通知
    func sendRunningNotification(to connectionID: UUID) {
        guard !isExtension else { return }
        send(direction: .mainToExtension, action: MainToExtensionAction.running.rawValue,
             data: RunningPayload(), to: connectionID)
    }

    /// 发送主程序退出通知
    func sendQuitNotification() {
        sendToExtension(.quit, data: Optional<Int>.none)
    }

    /// 发送点击事件确认（主程序已收到 click，供扩展判断可通信性）
    func sendActionAck(for request: Request) {
        guard !isExtension else { return }
        send(direction: .mainToExtension, action: MainToExtensionAction.actionAck.rawValue,
             data: request.id, to: request.connectionID)
    }

    /// Extension 发送心跳
    func sendHeartbeat(menuVersion: Int?) {
        sendToMain(.heartbeat, data: menuVersion ?? 0)
    }

    /// 请求菜单配置
    func requestMenuConfig() {
        sendToMain(.requestConfig, data: Optional<Int>.none)
    }

    /// Extension 发送点击事件
    func sendClickEvent(_ event: ClickEventPayload, id: UUID) -> LocalIPCTransport.SendResult {
        guard isExtension else { return .unavailable }
        return send(direction: .extensionToMain, action: ExtensionToMainAction.click.rawValue, data: event, id: id)
    }

    // MARK: - 解码辅助

    /// Decode only the payload received from the verified peer connection.
    func decode<T: Codable>(_ data: Data?, as type: T.Type = T.self) -> T? {
        guard let data = data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

}
