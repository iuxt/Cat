//
//  smc.swift
//  SMC
//
//  Created by Serhiy Mytrovtsiy on 25/05/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import IOKit

internal enum SMCKeys: UInt8 {
    case kernelIndex = 2
    case readBytes = 5
    case readIndex = 8
    case readKeyInfo = 9
}

internal struct SMCKeyData_t {
    typealias SMCBytes_t = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                            UInt8, UInt8, UInt8, UInt8)

    struct vers_t {
        var major: CUnsignedChar = 0
        var minor: CUnsignedChar = 0
        var build: CUnsignedChar = 0
        var reserved: CUnsignedChar = 0
        var release: CUnsignedShort = 0
    }

    struct LimitData_t {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    struct keyInfo_t {
        var dataSize: IOByteCount32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    var key: UInt32 = 0
    var vers = vers_t()
    var pLimitData = LimitData_t()
    var keyInfo = keyInfo_t()
    var padding: UInt16 = 0
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes_t = (UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                             UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                             UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                             UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                             UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                             UInt8(0), UInt8(0))
}

internal struct SMCVal_t {
    var key: String
    var dataSize: UInt32 = 0
    var dataType: String = ""
    var bytes: [UInt8] = Array(repeating: 0, count: 32)

    init(_ key: String) {
        self.key = key
    }
}

extension FourCharCode {
    init(fromString str: String) {
        precondition(str.count == 4)

        self = str.utf8.reduce(0) { sum, character in
            return sum << 8 | UInt32(character)
        }
    }

    func toString() -> String {
        return String(describing: UnicodeScalar(self >> 24 & 0xff)!) +
               String(describing: UnicodeScalar(self >> 16 & 0xff)!) +
               String(describing: UnicodeScalar(self >> 8  & 0xff)!) +
               String(describing: UnicodeScalar(self       & 0xff)!)
    }
}

extension UInt16 {
    init(bytes: (UInt8, UInt8)) {
        self = UInt16(bytes.0) << 8 | UInt16(bytes.1)
    }
}

extension UInt32 {
    init(bytes: (UInt8, UInt8, UInt8, UInt8)) {
        self = UInt32(bytes.0) << 24 | UInt32(bytes.1) << 16 | UInt32(bytes.2) << 8 | UInt32(bytes.3)
    }
}

public class SMC {
    public static let shared = SMC()
    private var conn: io_connect_t = 0
    private let keyInfoLock = NSLock()
    private var keyInfoCache: [UInt32: SMCKeyData_t.keyInfo_t] = [:]

    public init() {
        var result: kern_return_t
        var iterator: io_iterator_t = 0
        let device: io_object_t

        let matchingDictionary: CFMutableDictionary = IOServiceMatching("AppleSMC")
        result = IOServiceGetMatchingServices(kIOMainPortDefault, matchingDictionary, &iterator)
        if result != kIOReturnSuccess {
            print("Error IOServiceGetMatchingServices(): " + (String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error"))
            return
        }

        device = IOIteratorNext(iterator)
        IOObjectRelease(iterator)
        if device == 0 {
            print("Error IOIteratorNext(): " + (String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error"))
            return
        }

        result = IOServiceOpen(device, mach_task_self_, 0, &self.conn)
        IOObjectRelease(device)
        if result != kIOReturnSuccess {
            print("Error IOServiceOpen(): " + (String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error"))
            return
        }
    }

    deinit {
        let result = self.close()
        if result != kIOReturnSuccess {
            print("error close smc connection: " + (String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error"))
        }
    }

    public func close() -> kern_return_t {
        self.keyInfoLock.lock()
        defer { self.keyInfoLock.unlock() }
        self.keyInfoCache.removeAll()
        return IOServiceClose(self.conn)
    }

    public func getValue(_ key: String) -> Double? {
        var value = SMCVal_t(key)
        guard self.read(&value) == kIOReturnSuccess else { return nil }
        return Self.decode(value)
    }

    // A stopped fan or idle power rail can legitimately report all zero bytes.
    // A missing key is distinguished by the return status of read().
    static func decode(_ value: SMCVal_t) -> Double? {
        let bytes = value.bytes
        guard value.dataSize <= bytes.count else { return nil }
        switch (value.dataType, value.dataSize) {
        case ("ui8 ", 1): return Double(bytes[0])
        case ("ui16", 2): return Double(UInt16(bytes: (bytes[0], bytes[1])))
        case ("ui32", 4): return Double(UInt32(bytes: (bytes[0], bytes[1], bytes[2], bytes[3])))
        case ("flt ", 4):
            let number = bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
            return number.isFinite ? Double(number) : nil
        default:
            // spXY and fpXY encode the integer and fractional bit counts in hex.
            // spXY has a sign bit and uses big-endian two's complement.
            let type = value.dataType
            let signed = type.hasPrefix("sp")
            guard value.dataSize == 2, type.count == 4, signed || type.hasPrefix("fp"),
                  let integer = type.dropFirst(2).first?.hexDigitValue,
                  let fraction = type.last?.hexDigitValue,
                  integer + fraction == (signed ? 15 : 16) else { return nil }
            let raw = UInt16(bytes: (bytes[0], bytes[1]))
            return (signed ? Double(Int16(bitPattern: raw)) : Double(raw)) / Double(1 << fraction)
        }
    }

    public func getStringValue(_ key: String) -> String? {
        var value = SMCVal_t(key)
        guard self.read(&value) == kIOReturnSuccess, value.dataType == "{fds", value.dataSize > 4 else { return nil }
        // Fan descriptors begin with four metadata bytes followed by a 12-byte name.
        let bytes = value.bytes.prefix(min(16, Int(value.dataSize))).dropFirst(4).prefix { $0 != 0 }
        let name = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    public func getAllKeys() -> [String] {
        guard let count = getValue("#KEY"), (1...65535).contains(count) else { return [] }
        var keys: [String] = []
        for index in 0..<UInt32(count) {
            var input = SMCKeyData_t()
            var output = SMCKeyData_t()
            input.data8 = SMCKeys.readIndex.rawValue
            input.data32 = index
            let status = keyInfoLock.withLock {
                self.call(SMCKeys.kernelIndex.rawValue, input: &input, output: &output)
            }
            guard status == kIOReturnSuccess, output.result == 0, output.key != 0 else { continue }
            keys.append(output.key.toString())
        }
        return keys
    }

    private func read(_ value: UnsafeMutablePointer<SMCVal_t>) -> kern_return_t {
        guard value.pointee.key.count == 4, value.pointee.key.utf8.count == 4 else { return kIOReturnBadArgument }
        self.keyInfoLock.lock()
        defer { self.keyInfoLock.unlock() }

        var result: kern_return_t = 0
        var input = SMCKeyData_t()
        var output = SMCKeyData_t()

        input.key = FourCharCode(fromString: value.pointee.key)
        let keyInfo: SMCKeyData_t.keyInfo_t
        if let cached = self.keyInfoCache[input.key] {
            keyInfo = cached
        } else {
            input.data8 = SMCKeys.readKeyInfo.rawValue
            result = self.call(SMCKeys.kernelIndex.rawValue, input: &input, output: &output)
            if result != kIOReturnSuccess {
                return result
            }
            // SMC reports an unavailable key as 0x84 during sensor probing.
            if output.result == 0x84 { return kIOReturnNotFound }
            if output.result != 0 { return kIOReturnError }
            keyInfo = output.keyInfo
            guard keyInfo.dataSize > 0, keyInfo.dataSize <= value.pointee.bytes.count, keyInfo.dataType != 0 else {
                return kIOReturnBadArgument
            }
        }

        value.pointee.dataSize = UInt32(keyInfo.dataSize)
        value.pointee.dataType = keyInfo.dataType.toString()
        input.keyInfo.dataSize = keyInfo.dataSize
        input.data8 = SMCKeys.readBytes.rawValue

        result = self.call(SMCKeys.kernelIndex.rawValue, input: &input, output: &output)
        if result == kIOReturnSuccess && output.result == 0 {
            self.keyInfoCache[input.key] = keyInfo
        } else {
            self.keyInfoCache.removeValue(forKey: input.key)
        }
        if result != kIOReturnSuccess {
            return result
        }
        if output.result == 0x84 { return kIOReturnNotFound }
        if output.result != 0 { return kIOReturnError }

        memcpy(&value.pointee.bytes, &output.bytes, min(Int(value.pointee.dataSize), value.pointee.bytes.count))

        return kIOReturnSuccess
    }

    private func call(_ index: UInt8, input: inout SMCKeyData_t, output: inout SMCKeyData_t) -> kern_return_t {
        let inputSize = MemoryLayout<SMCKeyData_t>.stride
        var outputSize = MemoryLayout<SMCKeyData_t>.stride

        return IOConnectCallStructMethod(self.conn, UInt32(index), &input, inputSize, &output, &outputSize)
    }
}
