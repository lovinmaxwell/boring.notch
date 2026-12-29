//
//  ColourReaderSensor.swift
//  Notchyard
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Reads the ambient light sensor macOS uses for True Tone. There is no public API for it,
//  so this goes through IOKit's private HID event system calls, looked up at run time:
//  if one is missing (a future macOS) or the Mac has no colour light sensor, the colour
//  reader explains that instead of crashing. Read only; works inside the App Sandbox.
//
//  Adapted from nocamera by Cody Collier (MIT licence; see THIRD_PARTY_LICENSES).
//

import Darwin
import Foundation

/// The private IOKit HID event system functions the sensor needs.
private struct HIDEventSystemCalls: @unchecked Sendable {
    typealias CreateClient = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    typealias CopyServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    typealias ConformsTo = @convention(c) (CFTypeRef, UInt32, UInt32) -> DarwinBoolean
    typealias CopyEvent = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    typealias GetFloatValue = @convention(c) (CFTypeRef, Int32) -> Double
    typealias SetProperty = @convention(c) (CFTypeRef, CFString, CFTypeRef) -> DarwinBoolean

    let createClient: CreateClient
    let copyServices: CopyServices
    let copyEvent: CopyEvent
    let getFloatValue: GetFloatValue
    let conformsTo: ConformsTo?
    let setProperty: SetProperty?

    /// kIOHIDEventTypeAmbientLightSensor
    static let ambientLightEvent: Int64 = 12
    /// kHIDPage_AppleVendor, kHIDUsage_AppleVendor_AmbientLightSensor
    static let vendorPage: UInt32 = 0xFF00
    static let ambientLightUsage: UInt32 = 4

    /// Fields 7, 8 and 9 of the ambient light event are CIE X, Y and Z.
    static func field(_ index: Int32) -> Int32 { Int32(ambientLightEvent << 16) | index }

    static let shared: HIDEventSystemCalls? = load()

    private static func load() -> HIDEventSystemCalls? {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let createClient = symbol("IOHIDEventSystemClientCreate", as: CreateClient.self),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", as: CopyServices.self),
              let copyEvent = symbol("IOHIDServiceClientCopyEvent", as: CopyEvent.self),
              let getFloatValue = symbol("IOHIDEventGetFloatValue", as: GetFloatValue.self)
        else { return nil }
        return HIDEventSystemCalls(
            createClient: createClient,
            copyServices: copyServices,
            copyEvent: copyEvent,
            getFloatValue: getFloatValue,
            conformsTo: symbol("IOHIDServiceClientConformsTo", as: ConformsTo.self),
            setProperty: symbol("IOHIDServiceClientSetProperty", as: SetProperty.self)
        )
    }
}

/// The MacBook's ambient light sensor, open for one colour reader session. Releasing it
/// releases the event system client, and with it the faster report interval it asked for.
@MainActor
final class HIDAmbientLightSensor {
    private let calls: HIDEventSystemCalls
    private let client: CFTypeRef
    private let service: CFTypeRef

    private init(calls: HIDEventSystemCalls, client: CFTypeRef, service: CFTypeRef) {
        self.calls = calls
        self.client = client
        self.service = service
    }

    /// Opens the sensor, or says why it can't. `fastReports` asks for readings 50 times a
    /// second for as long as this sensor object lives.
    static func open(fastReports: Bool = true) -> Result<HIDAmbientLightSensor, ColourReaderUnavailable> {
        guard let calls = HIDEventSystemCalls.shared else { return .failure(.noSensorAccess) }
        guard let client = calls.createClient(nil)?.takeRetainedValue(),
              let services = calls.copyServices(client)?.takeRetainedValue() as? [CFTypeRef]
        else { return .failure(.noSensorAccess) }

        let candidates: [CFTypeRef]
        if let conformsTo = calls.conformsTo {
            candidates = services.filter {
                conformsTo($0, HIDEventSystemCalls.vendorPage, HIDEventSystemCalls.ambientLightUsage).boolValue
            }
        } else {
            candidates = services
        }
        let sensors = candidates.filter { service in
            guard let event = calls.copyEvent(service, HIDEventSystemCalls.ambientLightEvent, 0, 0) else { return false }
            event.release()
            return true
        }
        guard !sensors.isEmpty else { return .failure(.noLightSensor) }
        // Prefer one that already reports colour; in a dark room a True Tone sensor can read
        // zero until the screen lights up, so the session checks again once the page is lit.
        let service = sensors.first { sensor in
            Self.read(sensor, calls: calls).map { $0.sum > 0 } ?? false
        } ?? sensors[0]
        // The property belongs to this client, so it goes away with it.
        if fastReports {
            _ = calls.setProperty?(service, "ReportInterval" as CFString, 20_000 as CFNumber)
        }
        return .success(HIDAmbientLightSensor(calls: calls, client: client, service: service))
    }

    /// Whether this Mac has the calls and a light sensor, without keeping anything open.
    static func probe() -> ColourReaderUnavailable? {
        switch open(fastReports: false) {
        case .success: return nil
        case .failure(let reason): return reason
        }
    }

    /// The current reading, or nil when the sensor did not answer.
    func read() -> ColourXYZ? {
        Self.read(service, calls: calls)
    }

    private static func read(_ service: CFTypeRef, calls: HIDEventSystemCalls) -> ColourXYZ? {
        guard let event = calls.copyEvent(service, HIDEventSystemCalls.ambientLightEvent, 0, 0)?.takeRetainedValue() else {
            return nil
        }
        let reading = ColourXYZ(
            x: calls.getFloatValue(event, HIDEventSystemCalls.field(7)),
            y: calls.getFloatValue(event, HIDEventSystemCalls.field(8)),
            z: calls.getFloatValue(event, HIDEventSystemCalls.field(9))
        )
        guard reading.x.isFinite, reading.y.isFinite, reading.z.isFinite else { return nil }
        return reading
    }
}
