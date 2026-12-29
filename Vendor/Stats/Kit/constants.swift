//
//  constants.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import AppKit

public struct Popup_c_s {
    public let width: CGFloat = 280
    public let height: CGFloat = 300
    public let margins: CGFloat = 8
    public let spacing: CGFloat = 2
    public let headerHeight: CGFloat = 42
    public let separatorHeight: CGFloat = 30
    public let radius: CGFloat = 6
    public let processHeight: CGFloat = 22
    public let dashboardHeight: CGFloat = 120
}

public struct Widget_c_s {
    public let width: CGFloat = 32
    // The menu bar can include the camera area. Its 39 pt window still
    // hosts a 22 pt status button, with 18 pt available for the chart.
    var chartHeight: CGFloat {
        NSStatusBar.system.thickness - 4
    }
    public let spacing: CGFloat = 2
}

public struct Constants {
    public static let Popup: Popup_c_s = Popup_c_s()
    public static let Widget: Widget_c_s = Widget_c_s()

    public static let defaultProcessIcon = NSWorkspace.shared.icon(forFile: "/bin/bash")
}

public enum ModuleType: Int {
    case CPU
    case RAM
    case disk
    case network
    case GPU
    case sensors

    public var stringValue: String {
        switch self {
        case .CPU: return "CPU"
        case .RAM: return "RAM"
        case .disk: return "Disk"
        case .network: return "Network"
        case .GPU: return "GPU"
        case .sensors: return "Sensors"
        }
    }

    public var activityMonitorTab: Int? {
        switch self {
        case .CPU: return 0
        case .RAM: return 1
        case .disk: return 3
        case .network: return 4
        case .GPU, .sensors: return nil
        }
    }
}
