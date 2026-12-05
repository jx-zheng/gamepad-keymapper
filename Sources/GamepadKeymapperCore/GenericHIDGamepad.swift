import Foundation

/// One input element of a HID gamepad, as `IOHIDElement` describes it.
///
/// Kept free of IOKit so the parsing and mapping below run in unit tests on any platform.
struct HIDElementDescriptor: Equatable, Hashable, Codable {
    enum Kind: String, Equatable, Hashable, Codable {
        case button
        case axis
        case misc
        case other
    }

    var cookie: UInt32
    var kind: Kind
    var usagePage: Int
    var usage: Int
    var logicalMin: Int
    var logicalMax: Int

    /// `IOHIDElementType` raw values: 1 misc, 2 button, 3 axis. Everything else (output,
    /// feature, collection) is not an input this app reads.
    static func kind(forIOHIDElementType type: Int) -> Kind {
        switch type {
        case 1: return .misc
        case 2: return .button
        case 3: return .axis
        default: return .other
        }
    }
}

/// The parts of an `IOHIDDevice` that decide whether and how it is mapped.
struct HIDDeviceIdentity: Equatable, Codable {
    var vendorID: Int
    var productID: Int
    var product: String?
    var manufacturer: String?
    var primaryUsagePage: Int
    var primaryUsage: Int

    var hexIDs: String {
        String(format: "vid=0x%04X pid=0x%04X", vendorID, productID)
    }
}

enum HIDUsage {
    static let genericDesktopPage = 0x01
    static let simulationPage = 0x02
    static let buttonPage = 0x09

    static let joystick = 0x04
    static let gamePad = 0x05

    static let x = 0x30
    static let y = 0x31
    static let z = 0x32
    static let rx = 0x33
    static let ry = 0x34
    static let rz = 0x35
    static let hatSwitch = 0x39

    static let accelerator = 0xC4
    static let brake = 0xC5
}

/// Decides which HID devices the generic path owns.
enum GenericHIDMatcher {
    enum Decision: Equatable {
        case attach
        case skip(String)
    }

    /// Generic Desktop GamePad and Joystick top-level usages.
    static let matchedUsages: [(page: Int, usage: Int)] = [
        (HIDUsage.genericDesktopPage, HIDUsage.gamePad),
        (HIDUsage.genericDesktopPage, HIDUsage.joystick)
    ]

    /// GameController devices and Joy-Con keep their existing path. Only pads GameController
    /// does not support are attached here, so nothing is counted twice.
    static func decide(_ identity: HIDDeviceIdentity, gameControllerSupports: Bool) -> Decision {
        let isGamepadUsage = matchedUsages.contains {
            $0.page == identity.primaryUsagePage && $0.usage == identity.primaryUsage
        }
        guard isGamepadUsage else {
            return .skip("not a Generic Desktop gamepad or joystick usage")
        }
        if identity.vendorID == JoyConHIDReport.vendorID, JoyConHIDReport.side(productID: identity.productID) != nil {
            return .skip("Joy-Con uses GameController plus the Joy-Con HID path")
        }
        if gameControllerSupports {
            return .skip("GameController supports this device")
        }
        return .attach
    }
}

enum StickAxis: String, Equatable, Hashable, Codable {
    case x
    case y
}

/// What one HID element drives.
enum GenericHIDRole: Equatable, Hashable {
    case button(ControllerButton)
    case stick(StickSide, StickAxis)
    case trigger(ControllerButton)
    case hat
    case ignored(String)

    var summary: String {
        switch self {
        case .button(let button): return "button \(button.id)"
        case .stick(let side, let axis): return "stick \(side.rawValue).\(axis.rawValue)"
        case .trigger(let button): return "trigger \(button.id)"
        case .hat: return "hat dpad"
        case .ignored(let reason): return "ignored (\(reason))"
        }
    }
}

/// A per-device table: HID button number → control, plus which axis usages are sticks.
struct GenericHIDMapping: Equatable {
    var name: String
    /// Button page usage (1-based button number) → control.
    var buttons: [Int: ControllerButton]
    /// Generic Desktop axis usage → role. Built per device by `layout(…)` when nil.
    var axes: [Int: GenericHIDRole]?

    /// HORI’s vendor id. HORI also makes PlayStation and Xbox pads, so the vendor alone
    /// does not mean a Nintendo layout.
    static let horiVendorID = 0x0F0D
    /// HORIPAD for Nintendo Switch and the Pokkén pad, which share one report layout.
    static let horipadProductIDs: Set<Int> = [0x00C1, 0x0092]

    static let capture = ControllerButton.namedGCElement("Capture")

    /// Nintendo layout, by the printed labels. Buttons 15 and 16 are padding on these pads.
    static let horipad = GenericHIDMapping(
        name: "HORIPAD (Nintendo layout)",
        buttons: [
            1: .y,
            2: .b,
            3: .a,
            4: .x,
            5: .leftShoulder,
            6: .rightShoulder,
            7: .leftTrigger,
            8: .rightTrigger,
            9: .options,
            10: .menu,
            11: .leftStickClick,
            12: .rightStickClick,
            13: .home,
            14: capture
        ],
        axes: [
            HIDUsage.x: .stick(.left, .x),
            HIDUsage.y: .stick(.left, .y),
            HIDUsage.z: .stick(.right, .x),
            HIDUsage.rz: .stick(.right, .y)
        ]
    )

    /// Common order for unknown pads. Anything past 13 keeps a `gc:Button N` id so it is
    /// still mappable through “press a controller button”.
    static let generic = GenericHIDMapping(
        name: "Generic gamepad",
        buttons: [
            1: .a,
            2: .b,
            3: .x,
            4: .y,
            5: .leftShoulder,
            6: .rightShoulder,
            7: .leftTrigger,
            8: .rightTrigger,
            9: .options,
            10: .menu,
            11: .leftStickClick,
            12: .rightStickClick,
            13: .home
        ],
        axes: nil
    )

    static func forDevice(_ identity: HIDDeviceIdentity) -> GenericHIDMapping {
        if identity.vendorID == horiVendorID {
            if horipadProductIDs.contains(identity.productID) {
                return horipad
            }
            let product = (identity.product ?? "").lowercased()
            if product.contains("switch") || product.contains("nintendo") || product.contains("horipad s") {
                return horipad
            }
        }
        return generic
    }

    func button(forUsage usage: Int) -> ControllerButton {
        buttons[usage] ?? ControllerButton.namedGCElement("Button \(usage)")
    }
}

/// The element → role table for one attached device.
struct GenericHIDLayout: Equatable {
    struct Entry: Equatable {
        var element: HIDElementDescriptor
        var role: GenericHIDRole
    }

    var mappingName: String
    var entries: [UInt32: Entry]

    /// Every mapped control, for the Devices list. Includes the four d-pad directions when a hat exists.
    var controls: [ControllerButton] {
        var ids = Set<String>()
        var result: [ControllerButton] = []
        func add(_ button: ControllerButton) {
            if ids.insert(button.id).inserted { result.append(button) }
        }
        for entry in entries.values.sorted(by: { $0.element.cookie < $1.element.cookie }) {
            switch entry.role {
            case .button(let button), .trigger(let button):
                add(button)
            case .hat:
                [ControllerButton.dpadUp, .dpadDown, .dpadLeft, .dpadRight].forEach(add)
            case .stick, .ignored:
                break
            }
        }
        return result
    }

    var hasHat: Bool {
        entries.values.contains { $0.role == .hat }
    }

    func role(for cookie: UInt32) -> GenericHIDRole? {
        entries[cookie]?.role
    }

    /// Parses buttons, axes, and the hat switch generically, then applies the device table.
    ///
    /// Without a fixed axis table: X/Y are the left stick. If Rx/Ry exist they are the right
    /// stick and Z/Rz are analog triggers (Xbox-style HID); otherwise Z/Rz are the right stick
    /// (DirectInput-style). Simulation accelerator/brake are triggers.
    static func make(elements: [HIDElementDescriptor], mapping: GenericHIDMapping) -> GenericHIDLayout {
        let inputs = elements.filter { $0.kind != .other }
        let axisUsages = Set(inputs.filter { $0.usagePage == HIDUsage.genericDesktopPage }.map(\.usage))
        let axes = mapping.axes ?? defaultAxes(present: axisUsages)
        var entries: [UInt32: Entry] = [:]
        var claimed = Set<String>()
        for element in inputs.sorted(by: { $0.cookie < $1.cookie }) {
            var role = role(for: element, mapping: mapping, axes: axes)
            // One element per control. A duplicate (some descriptors repeat a usage) is ignored.
            let key: String?
            switch role {
            case .button(let button), .trigger(let button): key = button.id
            case .stick(let side, let axis): key = "stick.\(side.rawValue).\(axis.rawValue)"
            case .hat: key = "hat"
            case .ignored: key = nil
            }
            if let key, !claimed.insert(key).inserted {
                role = .ignored("duplicate of \(key)")
            }
            entries[element.cookie] = Entry(element: element, role: role)
        }
        return GenericHIDLayout(mappingName: mapping.name, entries: entries)
    }

    static func defaultAxes(present: Set<Int>) -> [Int: GenericHIDRole] {
        var axes: [Int: GenericHIDRole] = [
            HIDUsage.x: .stick(.left, .x),
            HIDUsage.y: .stick(.left, .y)
        ]
        if present.contains(HIDUsage.rx) || present.contains(HIDUsage.ry) {
            axes[HIDUsage.rx] = .stick(.right, .x)
            axes[HIDUsage.ry] = .stick(.right, .y)
            axes[HIDUsage.z] = .trigger(.leftTrigger)
            axes[HIDUsage.rz] = .trigger(.rightTrigger)
        } else {
            axes[HIDUsage.z] = .stick(.right, .x)
            axes[HIDUsage.rz] = .stick(.right, .y)
        }
        return axes
    }

    private static func role(
        for element: HIDElementDescriptor,
        mapping: GenericHIDMapping,
        axes: [Int: GenericHIDRole]
    ) -> GenericHIDRole {
        switch element.usagePage {
        case HIDUsage.buttonPage:
            guard element.usage > 0 else { return .ignored("button usage 0") }
            return .button(mapping.button(forUsage: element.usage))
        case HIDUsage.genericDesktopPage:
            if element.usage == HIDUsage.hatSwitch {
                return hatSpan(element) != nil ? .hat : .ignored("hat with \(element.logicalMax - element.logicalMin + 1) positions")
            }
            guard element.logicalMax > element.logicalMin else { return .ignored("axis without a range") }
            return axes[element.usage] ?? .ignored("unmapped desktop usage 0x\(String(element.usage, radix: 16))")
        case HIDUsage.simulationPage:
            guard element.logicalMax > element.logicalMin else { return .ignored("axis without a range") }
            switch element.usage {
            case HIDUsage.brake: return .trigger(.leftTrigger)
            case HIDUsage.accelerator: return .trigger(.rightTrigger)
            default: return .ignored("unmapped simulation usage")
            }
        default:
            return .ignored("page 0x\(String(element.usagePage, radix: 16))")
        }
    }

    /// 8-way or 4-way hats only.
    static func hatSpan(_ element: HIDElementDescriptor) -> Int? {
        let positions = element.logicalMax - element.logicalMin + 1
        return positions == 8 || positions == 4 ? positions : nil
    }
}

enum GenericHIDDecode {
    /// −1…1. HID Y grows downward; GameController and this app treat +Y as up.
    static func axis(_ value: Int, min: Int, max: Int, invert: Bool) -> Double {
        guard max > min else { return 0 }
        let clamped = Swift.min(max, Swift.max(min, value))
        var normalized = Double(clamped - min) / Double(max - min) * 2 - 1
        if invert { normalized = -normalized }
        return normalized
    }

    /// 0…1 for an analog trigger.
    static func trigger(_ value: Int, min: Int, max: Int) -> Double {
        guard max > min else { return 0 }
        let clamped = Swift.min(max, Swift.max(min, value))
        return Double(clamped - min) / Double(max - min)
    }

    /// Directions held for a hat value. Out of range is the null (centered) state.
    static func hat(_ value: Int, min: Int, max: Int) -> Set<ControllerButton> {
        let positions = max - min + 1
        let index = value - min
        guard index >= 0, index < positions else { return [] }
        if positions == 4 {
            return [[.dpadUp], [.dpadRight], [.dpadDown], [.dpadLeft]][index]
        }
        guard positions == 8 else { return [] }
        let table: [Set<ControllerButton>] = [
            [.dpadUp],
            [.dpadUp, .dpadRight],
            [.dpadRight],
            [.dpadDown, .dpadRight],
            [.dpadDown],
            [.dpadDown, .dpadLeft],
            [.dpadLeft],
            [.dpadUp, .dpadLeft]
        ]
        return table[index]
    }

    /// Coarse stick position for logs: center, up, down, left, right.
    static func stickRegion(x: Double, y: Double, threshold: Double = 0.5) -> String {
        guard Swift.max(abs(x), abs(y)) >= threshold else { return "center" }
        if abs(x) > abs(y) {
            return x > 0 ? "right" : "left"
        }
        return y > 0 ? "up" : "down"
    }
}

enum GenericHIDEvent: Equatable {
    case button(ControllerButton, pressed: Bool)
    case stick(StickSide, x: Double, y: Double)
}

/// Turns element value changes into button edges and stick samples. Pure, so it is unit-tested.
struct GenericHIDState {
    let layout: GenericHIDLayout
    private(set) var down: Set<ControllerButton> = []
    private var sticks: [StickSide: (x: Double, y: Double)] = [:]

    /// Same hysteresis as the GameController trigger path.
    static let triggerPress = 0.25
    static let triggerRelease = 0.12

    init(layout: GenericHIDLayout) {
        self.layout = layout
    }

    mutating func ingest(cookie: UInt32, value: Int) -> [GenericHIDEvent] {
        guard let entry = layout.entries[cookie] else { return [] }
        let element = entry.element
        switch entry.role {
        case .button(let button):
            return set(button, pressed: value != 0)
        case .trigger(let button):
            let amount = GenericHIDDecode.trigger(value, min: element.logicalMin, max: element.logicalMax)
            let was = down.contains(button)
            let now: Bool
            if amount >= Self.triggerPress {
                now = true
            } else if amount <= Self.triggerRelease {
                now = false
            } else {
                now = was
            }
            return set(button, pressed: now)
        case .hat:
            let held = GenericHIDDecode.hat(value, min: element.logicalMin, max: element.logicalMax)
            var events: [GenericHIDEvent] = []
            for button in [ControllerButton.dpadUp, .dpadDown, .dpadLeft, .dpadRight] {
                events += set(button, pressed: held.contains(button))
            }
            return events
        case .stick(let side, let axis):
            let normalized = GenericHIDDecode.axis(value, min: element.logicalMin, max: element.logicalMax, invert: axis == .y)
            var current = sticks[side] ?? (0, 0)
            switch axis {
            case .x: current.x = normalized
            case .y: current.y = normalized
            }
            if let previous = sticks[side], previous.x == current.x, previous.y == current.y {
                return []
            }
            sticks[side] = current
            return [.stick(side, x: current.x, y: current.y)]
        case .ignored:
            return []
        }
    }

    /// Release everything, for unplug. Sticks return to center.
    mutating func releaseAll() -> [GenericHIDEvent] {
        var events: [GenericHIDEvent] = down.sorted { $0.id < $1.id }.map { .button($0, pressed: false) }
        down.removeAll()
        for side in sticks.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            events.append(.stick(side, x: 0, y: 0))
        }
        sticks.removeAll()
        return events
    }

    private mutating func set(_ button: ControllerButton, pressed: Bool) -> [GenericHIDEvent] {
        if pressed {
            guard down.insert(button).inserted else { return [] }
        } else {
            guard down.remove(button) != nil else { return [] }
        }
        return [.button(button, pressed: pressed)]
    }
}
