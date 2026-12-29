//
//  PopupHotKeys.swift
//  Kit
//
//  Adapted from Stats' Kit/helpers.swift and Kit/extensions.swift.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Carbon
import SwiftUI

internal struct PopupHotKey: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32

    private static let modifierFlags: [UInt16: Int] = [59: controlKey, 60: shiftKey, 55: cmdKey, 58: optionKey]
    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]

    init?(_ binding: [UInt16]) {
        guard let key = binding.last, key < 128, !(54...63).contains(key) else { return nil }

        var flags = 0
        for code in binding.dropLast() {
            guard let flag = Self.modifierFlags[code], flags & flag == 0 else { return nil }
            flags |= flag
        }
        guard flags & (controlKey | cmdKey | optionKey) != 0 || Self.functionKeys.contains(Int(key)) else { return nil }

        self.keyCode = UInt32(key)
        self.modifiers = UInt32(flags)
    }
}

// Cat creates modules lazily and can disable them individually. Keep the active
// targets weak and dispatch through the same action as a status button click.
final class PopupHotKeys {
    static let shared = PopupHotKeys()
    private static let signature: OSType = 0x4361744D // CatM
    private let modules = NSHashTable<Module>.weakObjects()
    private var handler: EventHandlerRef?
    private var hotKeys: [EventHotKeyRef] = []
    var recording = false { didSet { self.refresh() } }

    private init() {}

    func add(_ module: Module) {
        self.modules.add(module)
        self.refresh()
    }

    func remove(_ module: Module) {
        self.modules.remove(module)
        self.refresh()
    }

    private func installHandler() -> Bool {
        if self.handler != nil { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == PopupHotKeys.signature,
                  let module = PopupHotKeys.shared.modules.allObjects.first(where: { $0.enabled && $0.moduleType.rawValue == Int(id.id) }),
                  let widget = module.menuBar.activeWidgets.first else { return OSStatus(eventNotHandledErr) }
            widget.togglePopup()
            return noErr
        }, 1, &type, nil, &self.handler)
        guard status == noErr else {
            error("Failed to install popup hot key handler: \(status)")
            return false
        }
        return true
    }

    func refresh() {
        self.hotKeys.forEach { UnregisterEventHotKey($0) }
        self.hotKeys.removeAll()
        if !self.recording {
            self.registerActiveShortcuts()
        }
        if self.hotKeys.isEmpty, let handler = self.handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }

    private func registerActiveShortcuts() {
        var registered: Set<PopupHotKey> = []
        // Use Stats' module order in case two modules share the same shortcut.
        let active = self.modules.allObjects.sorted { $0.moduleType.rawValue < $1.moduleType.rawValue }
        for module in active where module.enabled {
            guard let shortcut = PopupHotKey(module.popupKeyboardShortcut),
                  !module.menuBar.activeWidgets.isEmpty,
                  registered.insert(shortcut).inserted else { continue }
            guard self.installHandler() else { return }

            let id = EventHotKeyID(signature: Self.signature, id: UInt32(module.moduleType.rawValue))
            var hotKey: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
            guard status == noErr, let hotKey else {
                error("Failed to register \(module.name) popup hot key: \(status)")
                continue
            }
            self.hotKeys.append(hotKey)
        }
    }
}

// As in Stats, starting and then stopping recording with no key clears the
// shortcut. Losing focus cancels the recording without changing the binding.
struct PopupShortcutRecorder: View {
    @State private var recording: ShortcutRecording
    let onCommit: ([UInt16]) -> Void

    init(value: [UInt16], onCommit: @escaping ([UInt16]) -> Void) {
        _recording = State(initialValue: ShortcutRecording(value: value))
        self.onCommit = onCommit
    }

    var body: some View {
        HStack {
            Text(recording.label)
            Button {
                if recording.isListening {
                    onCommit(recording.finish())
                } else {
                    recording.start()
                }
            } label: {
                Image(systemName: recording.isListening ? "stop.circle.fill" : "record.circle")
                    .imageScale(.large)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(localizedString("Keyboard shortcut"))
            .accessibilityValue(recording.label)
        }
        .onDisappear { recording.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { event in
            if let window = event.object as? NSWindow, recording.window === window {
                recording.cancel()
            }
        }
    }
}

// RegisterEventHotKey requires physical key codes. SwiftUI's logical KeyPress
// cannot distinguish every layout or intercept a menu key equivalent.
@Observable private final class ShortcutRecording {
    private var value: [UInt16]
    private var pendingValue: [UInt16] = []
    private var monitor: Any?
    private var display: String?
    weak var window: NSWindow?

    var isListening: Bool { monitor != nil }
    var label: String { display ?? (value.isEmpty ? localizedString("Disabled") : parseValue(value)) }

    init(value: [UInt16]) { self.value = value }

    deinit { cancel() }

    func start() {
        // An accessory app can receive a click before it becomes key.
        guard monitor == nil, let window = NSApp.keyWindow ?? NSApp.orderedWindows.first(where: {
            $0.isVisible && $0.canBecomeKey
        }) else { return }
        self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            self.handleKeyEvent(event)
            return event.type == .keyDown ? nil : event
        }
        guard monitor != nil else { return }
        PopupHotKeys.shared.recording = true
        display = localizedString("Listening...")
        pendingValue = []
    }

    func finish() -> [UInt16] {
        value = pendingValue
        cancel()
        return value
    }

    func cancel() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        self.window = nil
        display = nil
        PopupHotKeys.shared.recording = false
    }

    private func handleKeyEvent(_ event: NSEvent) {
        if pendingValue.isEmpty { pendingValue = value }
        var keys: [UInt16] = []
        if event.modifierFlags.contains(.control) { keys.append(59) }
        if event.modifierFlags.contains(.shift) { keys.append(60) }
        if event.modifierFlags.contains(.command) { keys.append(55) }
        if event.modifierFlags.contains(.option) { keys.append(58) }

        if event.type == .keyDown {
            keys.append(event.keyCode)
            guard PopupHotKey(keys) != nil else {
                pendingValue = value
                display = localizedString("Unavailable")
                return
            }
            pendingValue = keys
        }
        display = parseValue(keys.isEmpty ? pendingValue : keys)
    }

    private func parseValue(_ list: [UInt16]) -> String {
        return list.compactMap { self.keyName(virtualKeyCode: $0) }.joined(separator: " + ")
    }

    private func keyName(virtualKeyCode: UInt16) -> String? {
        if virtualKeyCode == 59 {
            return "Control"
        } else if virtualKeyCode == 60 {
            return "Shift"
        } else if virtualKeyCode == 55 {
            return "Command"
        } else if virtualKeyCode == 58 {
            return "Option"
        }

        let maxNameLength = 4
        var nameBuffer = [UniChar](repeating: 0, count: maxNameLength)
        var nameLength = 0

        let modifierKeys = UInt32(alphaLock >> 8) & 0xFF // Caps Lock
        var deadKeys: UInt32 = 0
        let keyboardType = UInt32(LMGetKbdType())

        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            NSLog("Could not get keyboard layout data")
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        let osStatus = layoutData.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, virtualKeyCode, UInt16(kUCKeyActionDown),
                           modifierKeys, keyboardType, UInt32(kUCKeyTranslateNoDeadKeysMask),
                           &deadKeys, maxNameLength, &nameLength, &nameBuffer)
        }
        guard osStatus == noErr else {
            NSLog("Code: 0x%04X  Status: %+i", virtualKeyCode, osStatus)
            return nil
        }

        return String(utf16CodeUnits: nameBuffer, count: nameLength)
    }
}
