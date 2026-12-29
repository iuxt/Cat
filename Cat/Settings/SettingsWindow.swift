//
//  SettingsWindow.swift
//  Cat
//
//  Created by 李旭 on 2024/9/25.
//

import AppKit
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
        .background(SettingsWindowObserver(phase: $phase))
        .onAppear {
            // Reopening a covered window need not change its occlusion state.
            // Mount its pages now, leaving previews paused until it is exposed.
            if phase == .closed { phase = .covered }
        }
    }
}

private enum SettingsWindowPhase {
    case visible, covered, closed
}

/// A menu bar app can remain inactive even when its window is on screen.
/// Observe only the containing window, independently of other Cat panels.
private struct SettingsWindowObserver: NSViewRepresentable {
    @Binding var phase: SettingsWindowPhase

    func makeNSView(context: Context) -> Observer {
        let observer = Observer()
        observer.phase = $phase
        return observer
    }

    func updateNSView(_ observer: Observer, context: Context) {}

    final class Observer: NSView {
        var phase: Binding<SettingsWindowPhase>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            for name in [NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification,
                         NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didBecomeKeyNotification] {
                center.removeObserver(self, name: name, object: nil)
                if let window {
                    center.addObserver(self, selector: #selector(changed), name: name, object: window)
                }
            }
            // The view may attach during a SwiftUI update, after the first notification.
            Task { @MainActor [weak self] in self?.refresh() }
        }

        @objc private func changed(_ event: Notification) {
            if event.name == NSWindow.willCloseNotification {
                phase?.wrappedValue = .closed
            } else {
                refresh()
            }
        }

        private func refresh() {
            guard let window, let phase else { return }
            if window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) {
                phase.wrappedValue = .visible
            } else if phase.wrappedValue != .closed {
                phase.wrappedValue = .covered
            }
        }
    }
}
