//
//  SettingsWindow.swift
//  Cat
//
//  Created by 李旭 on 2024/9/25.
//

import Combine
import SwiftUI

@available(macOS 27, *)
struct SettingsWindow: Scene {
    static let windowID = "cat-settings"

    let appState: AppState
    let inputMethods: InputMethodService
    let decryption: PGPDecryptionWindowPresenter
    let monitors: ResourceMonitorService
    @StateObject private var windowRequests = SettingsWindowRequests()
    @Environment(\.openWindow) private var openWindow
    
    @EnvironmentObject var updateManager: UpdateManager
    
    var body: some Scene {
        Window("Cat", id: SettingsWindow.windowID) {
            SettingsWindowContent {
                SettingsView(initialTab: monitors.requestedSettings?.settingsTab ?? .actions, decryption: decryption)
                    .environmentObject(appState)
                    .environmentObject(inputMethods)
                    .environmentObject(monitors)
                    .environmentObject(updateManager)
                    .onDisappear {
                        monitors.releaseSettingsControls()
                        IconCache.shared.clearCache()
                        FileTypeIconProvider.shared.clearCache()
                    }
            }
            .frame(minWidth: 900, minHeight: 640)
        }
        .commandsRemoved()
        .windowResizability(.contentSize)
        .defaultSize(width: 960, height: 700)
        .windowToolbarStyle(.unified)
        // 压缩包打开事件由 AppDelegate 交给 ArchiveBrowserPresenter 处理。
        // 禁止 SwiftUI 同时为文件打开事件创建主窗口；启动抑制不覆盖这条路径。
        .handlesExternalEvents(matching: [])
        // SwiftUI Window scene 默认随 App 启动自动打开——常驻后台工具不该如此。
        // 抑制启动时自动弹出，设置窗口只经由菜单栏图标（openWindow(id:)）
        // 或手动打开 App 时展示；离线提示启动保持静默。
        // restorationBehavior 进一步禁止系统还原
        // 上次会话的窗口状态。
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .onChange(of: windowRequests.generation) {
            showSettingsWindow(openWindow: openWindow)
        }
    }
    
}

/// SwiftUI may keep a single Window's host around for the next open request.
/// Release the pages on close, but keep drafts mounted while merely covered.
struct SettingsWindowContent<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var phase = SettingsWindowPhase.covered

    var body: some View {
        ZStack {
            if phase != .closed {
                content().environment(\.isSettingsWindowVisible, phase == .visible)
            } else {
                Color.clear
            }
        }
        .onReceive(Self.windowEvents) { event in
            guard let window = event.object as? NSWindow,
                  window.identifier?.rawValue == SettingsWindow.windowID else { return }
            if event.name == NSWindow.willCloseNotification {
                phase = .closed
            } else {
                refresh(window)
            }
        }
        .onAppear {
            // Reopening a covered window need not change its occlusion state.
            // Mount its pages now, leaving previews paused until it is exposed.
            if phase == .closed { phase = .covered }
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == SettingsWindow.windowID }) {
                refresh(window)
            }
        }
    }

    // An accessory app can be inactive with visible windows. Track only
    // settings, independently of Cat's file tools and pinned monitor panels.
    private static var windowEvents: some Publisher<Notification, Never> {
        let names = [NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didBecomeKeyNotification]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
    }

    private func refresh(_ window: NSWindow) {
        if window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) {
            phase = .visible
        } else if phase != .closed {
            phase = .covered
        }
    }
}

private enum SettingsWindowPhase {
    case visible, covered, closed
}
