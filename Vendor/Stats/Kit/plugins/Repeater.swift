//
//  Repeater.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 27/06/2022.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2022 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation

internal final class Repeater {
    private let timer: DispatchSourceTimer

    init(seconds: Int, queue: DispatchQueue, callback: @escaping () -> Void) {
        self.timer = DispatchSource.makeTimerSource(queue: queue)
        self.timer.setEventHandler(handler: callback)
        self.reset(seconds: seconds)
        self.timer.resume()
    }

    deinit {
        self.timer.cancel()
    }

    func reset(seconds: Int, after delay: DispatchTimeInterval = .seconds(0)) {
        self.timer.schedule(deadline: .now() + delay, repeating: .seconds(seconds), leeway: .milliseconds(200))
    }
}
