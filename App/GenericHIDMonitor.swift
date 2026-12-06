import Foundation
import GameController
import IOKit
import IOKit.hid
import os

/// Reads USB/Bluetooth gamepads GameController does not recognise, such as a HORIPAD.
///
/// Modelled on `JoyConHIDMonitor`: one IOHIDManager on the main run loop, devices opened
/// without seizing. Matching is by top-level usage (Generic Desktop GamePad / Joystick), and
/// any device GameController supports, plus Joy-Con, is skipped so nothing is counted twice.
/// Element parsing and the per-device mapping table live in `GenericHIDGamepad.swift`.
final class GenericHIDMonitor {
    struct Callbacks {
        var edge: (_ sessionID: String, _ category: String, _ button: ControllerButton, _ pressed: Bool) -> Void
        var stick: (_ sessionID: String, _ category: String, _ side: StickSide, _ x: Double, _ y: Double) -> Void
        var topology: () -> Void
        var disconnected: (_ sessionID: String) -> Void
    }

    private let log = Logger(subsystem: "app.gamepadkeymapper", category: "generic-hid")
    private let callbacks: Callbacks
    private var manager: IOHIDManager?
    private var started = false
    private let lock = NSLock()
    /// Mutated on the main thread only; the lock covers reads from the mapper queue.
    private var pads: [ObjectIdentifier: GenericHIDPad] = [:]

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    func start() {
        let start = { self.open() }
        if Thread.isMainThread {
            start()
        } else {
            DispatchQueue.main.async(execute: start)
        }
    }

    func stop() {
        let stop = { self.close() }
        if Thread.isMainThread {
            stop()
        } else {
            DispatchQueue.main.async(execute: stop)
        }
    }

    func snapshots(pressed: (String) -> [String]) -> [ControllerSnapshot] {
        lock.lock()
        let current = pads.values.sorted { $0.displayName < $1.displayName }
        lock.unlock()
        return current.map { pad in
            ControllerSnapshot(
                id: pad.sessionID,
                name: pad.displayName,
                category: pad.category,
                battery: nil,
                hasMotion: false,
                elementNames: pad.elementNames,
                pressed: pressed(pad.sessionID)
            )
        }
    }

    private func open() {
        guard !started else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Any]] = GenericHIDMatcher.matchedUsages.map {
            [kIOHIDDeviceUsagePageKey as String: $0.page, kIOHIDDeviceUsageKey as String: $0.usage]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, Self.deviceAdded, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, Self.deviceRemoved, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        started = true
        log.notice("generic HID manager started open=\(opened, privacy: .public)")
        if let raw = IOHIDManagerCopyDevices(manager) {
            for case let device as IOHIDDevice in raw as NSSet {
                add(device)
            }
        }
    }

    private func close() {
        guard started, let manager else { return }
        lock.lock()
        let current = Array(pads.values)
        pads.removeAll()
        lock.unlock()
        for pad in current {
            pad.unregister()
            IOHIDDeviceClose(pad.device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        started = false
    }

    fileprivate func add(_ device: IOHIDDevice) {
        let id = ObjectIdentifier(device)
        lock.lock()
        let known = pads[id] != nil
        lock.unlock()
        guard !known else { return }

        let identity = Self.identity(of: device)
        let supported = GCController.supportsHIDDevice(device)
        let decision = GenericHIDMatcher.decide(identity, gameControllerSupports: supported)
        let decisionText: String
        switch decision {
        case .attach: decisionText = "attach"
        case .skip(let reason): decisionText = "skip (\(reason))"
        }
        log.notice("generic HID seen \(identity.hexIDs, privacy: .public) product=\(identity.product ?? "?", privacy: .public) manufacturer=\(identity.manufacturer ?? "?", privacy: .public) usage=\(identity.primaryUsagePage, privacy: .public):\(identity.primaryUsage, privacy: .public) gameController=\(supported, privacy: .public) decision=\(decisionText, privacy: .public)")
        guard decision == .attach else { return }

        let elements = Self.elements(of: device)
        let mapping = GenericHIDMapping.forDevice(identity)
        let layout = GenericHIDLayout.make(elements: elements, mapping: mapping)
        let controls = layout.controls.map(\.id).joined(separator: ",")
        log.notice("generic HID mapping \(identity.hexIDs, privacy: .public) table=\(mapping.name, privacy: .public) elements=\(elements.count, privacy: .public) hat=\(layout.hasHat, privacy: .public) controls=\(controls, privacy: .public)")
        for entry in layout.entries.values.sorted(by: { $0.element.cookie < $1.element.cookie }) {
            let element = entry.element
            log.notice("generic HID element cookie=\(element.cookie, privacy: .public) kind=\(element.kind.rawValue, privacy: .public) page=0x\(String(element.usagePage, radix: 16), privacy: .public) usage=0x\(String(element.usage, radix: 16), privacy: .public) range=\(element.logicalMin, privacy: .public)...\(element.logicalMax, privacy: .public) -> \(entry.role.summary, privacy: .public)")
        }
        if let data = try? JSONEncoder().encode(elements), let json = String(data: data, encoding: .utf8) {
            log.notice("generic HID elements \(identity.hexIDs, privacy: .public) json=\(json, privacy: .public)")
        }

        let product = identity.product?.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = (product?.isEmpty == false ? product : nil) ?? "USB Gamepad"
        let vendor = identity.manufacturer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String
        if let vendor, !vendor.isEmpty, vendor != category {
            displayName = "\(vendor) · \(category)"
        } else {
            displayName = category
        }
        let bits = UInt(bitPattern: id)
        let pad = GenericHIDPad(
            device: device,
            sessionID: "\(category)#hid\(bits)",
            category: category,
            displayName: displayName,
            elementNames: layout.controls.map(\.id).sorted().map { ControllerButton(id: $0).displayName },
            state: GenericHIDState(layout: layout)
        )
        pad.owner = self
        let opened = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if opened != kIOReturnSuccess {
            // Same as the Joy-Con path: keep the callback, manager-level values may still arrive.
            log.error("generic HID device open failed \(identity.hexIDs, privacy: .public): \(opened, privacy: .public)")
        }
        pad.register()
        lock.lock()
        pads[id] = pad
        lock.unlock()
        log.notice("generic HID attached \(identity.hexIDs, privacy: .public) session=\(pad.sessionID, privacy: .public)")
        callbacks.topology()
    }

    fileprivate func remove(_ device: IOHIDDevice) {
        let id = ObjectIdentifier(device)
        lock.lock()
        let pad = pads.removeValue(forKey: id)
        lock.unlock()
        guard let pad else { return }
        deliver(pad.state.releaseAll(), from: pad)
        pad.unregister()
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        log.notice("generic HID detached session=\(pad.sessionID, privacy: .public)")
        callbacks.disconnected(pad.sessionID)
        callbacks.topology()
    }

    fileprivate func handle(_ pad: GenericHIDPad, cookie: UInt32, value: Int) {
        deliver(pad.state.ingest(cookie: cookie, value: value), from: pad)
    }

    private func deliver(_ events: [GenericHIDEvent], from pad: GenericHIDPad) {
        for event in events {
            switch event {
            case .button(let button, let pressed):
                log.notice("generic HID button \(button.id, privacy: .public) \(pressed ? "down" : "up", privacy: .public) session=\(pad.sessionID, privacy: .public)")
                callbacks.edge(pad.sessionID, pad.category, button, pressed)
            case .stick(let side, let x, let y):
                let region = GenericHIDDecode.stickRegion(x: x, y: y)
                if pad.stickRegions[side] != region {
                    pad.stickRegions[side] = region
                    log.notice("generic HID stick \(side.rawValue, privacy: .public) \(region, privacy: .public) x=\(x, format: .fixed(precision: 2), privacy: .public) y=\(y, format: .fixed(precision: 2), privacy: .public) session=\(pad.sessionID, privacy: .public)")
                }
                callbacks.stick(pad.sessionID, pad.category, side, x, y)
            }
        }
    }

    private static func identity(of device: IOHIDDevice) -> HIDDeviceIdentity {
        HIDDeviceIdentity(
            vendorID: number(device, kIOHIDVendorIDKey as CFString) ?? 0,
            productID: number(device, kIOHIDProductIDKey as CFString) ?? 0,
            product: IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String,
            manufacturer: IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String,
            primaryUsagePage: number(device, kIOHIDPrimaryUsagePageKey as CFString) ?? 0,
            primaryUsage: number(device, kIOHIDPrimaryUsageKey as CFString) ?? 0
        )
    }

    private static func elements(of device: IOHIDDevice) -> [HIDElementDescriptor] {
        guard let raw = IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) else { return [] }
        var result: [HIDElementDescriptor] = []
        for case let element as IOHIDElement in raw as NSArray {
            let kind = HIDElementDescriptor.kind(forIOHIDElementType: Int(IOHIDElementGetType(element).rawValue))
            guard kind != .other else { continue }
            result.append(HIDElementDescriptor(
                cookie: UInt32(IOHIDElementGetCookie(element)),
                kind: kind,
                usagePage: Int(IOHIDElementGetUsagePage(element)),
                usage: Int(IOHIDElementGetUsage(element)),
                logicalMin: IOHIDElementGetLogicalMin(element),
                logicalMax: IOHIDElementGetLogicalMax(element)
            ))
        }
        return result
    }

    private static func number(_ device: IOHIDDevice, _ key: CFString) -> Int? {
        let value = IOHIDDeviceGetProperty(device, key)
        if let number = value as? NSNumber { return number.intValue }
        if let number = value as? Int { return number }
        return nil
    }

    private static let deviceAdded: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        Unmanaged<GenericHIDMonitor>.fromOpaque(context).takeUnretainedValue().add(device)
    }

    private static let deviceRemoved: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        Unmanaged<GenericHIDMonitor>.fromOpaque(context).takeUnretainedValue().remove(device)
    }
}

private final class GenericHIDPad {
    weak var owner: GenericHIDMonitor?
    let device: IOHIDDevice
    let sessionID: String
    let category: String
    let displayName: String
    let elementNames: [String]
    /// Main thread only.
    var state: GenericHIDState
    var stickRegions: [StickSide: String] = [:]
    private var registered = false

    init(device: IOHIDDevice, sessionID: String, category: String, displayName: String, elementNames: [String], state: GenericHIDState) {
        self.device = device
        self.sessionID = sessionID
        self.category = category
        self.displayName = displayName
        self.elementNames = elementNames
        self.state = state
    }

    func register() {
        guard !registered else { return }
        registered = true
        IOHIDDeviceRegisterInputValueCallback(device, Self.value, Unmanaged.passUnretained(self).toOpaque())
    }

    func unregister() {
        guard registered else { return }
        registered = false
        IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
    }

    private static let value: IOHIDValueCallback = { context, _, _, value in
        guard let context else { return }
        let pad = Unmanaged<GenericHIDPad>.fromOpaque(context).takeUnretainedValue()
        let element = IOHIDValueGetElement(value)
        pad.owner?.handle(pad, cookie: UInt32(IOHIDElementGetCookie(element)), value: IOHIDValueGetIntegerValue(value))
    }
}
