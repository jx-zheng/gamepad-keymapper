import XCTest
@testable import GamepadKeymapperCore

final class GenericHIDTests: XCTestCase {
    private func identity(vid: Int = 0x1234, pid: Int = 0x5678, product: String? = nil, page: Int = 1, usage: Int = 5) -> HIDDeviceIdentity {
        HIDDeviceIdentity(vendorID: vid, productID: pid, product: product, manufacturer: nil, primaryUsagePage: page, primaryUsage: usage)
    }

    // MARK: Matching

    func testMatcherAttachesGamepadAndJoystickUsagesOnly() {
        XCTAssertEqual(GenericHIDMatcher.decide(identity(usage: 5), gameControllerSupports: false), .attach)
        XCTAssertEqual(GenericHIDMatcher.decide(identity(usage: 4), gameControllerSupports: false), .attach)
        guard case .skip = GenericHIDMatcher.decide(identity(usage: 6), gameControllerSupports: false) else {
            return XCTFail("keyboard usage must be skipped")
        }
        guard case .skip = GenericHIDMatcher.decide(identity(page: 0x0C, usage: 5), gameControllerSupports: false) else {
            return XCTFail("other pages must be skipped")
        }
    }

    func testMatcherLeavesGameControllerDevicesAndJoyConAlone() {
        XCTAssertEqual(
            GenericHIDMatcher.decide(identity(vid: 0x045E, pid: 0x0B13), gameControllerSupports: true),
            .skip("GameController supports this device")
        )
        XCTAssertEqual(
            GenericHIDMatcher.decide(identity(vid: 0x057E, pid: 0x2006), gameControllerSupports: false),
            .skip("Joy-Con uses GameController plus the Joy-Con HID path")
        )
        XCTAssertEqual(
            GenericHIDMatcher.decide(identity(vid: 0x057E, pid: 0x2007), gameControllerSupports: false),
            .skip("Joy-Con uses GameController plus the Joy-Con HID path")
        )
        XCTAssertEqual(GenericHIDMatcher.decide(HORIPADFixture.identity, gameControllerSupports: false), .attach)
    }

    func testMappingTableIsKeyedByVendorAndProduct() {
        XCTAssertEqual(GenericHIDMapping.forDevice(HORIPADFixture.identity).name, GenericHIDMapping.horipad.name)
        XCTAssertEqual(GenericHIDMapping.forDevice(identity(vid: 0x0F0D, pid: 0x0092)).name, GenericHIDMapping.horipad.name)
        // A HORI PlayStation-style pad keeps the generic table.
        XCTAssertEqual(GenericHIDMapping.forDevice(identity(vid: 0x0F0D, pid: 0x0066, product: "HORIPAD 4")).name, GenericHIDMapping.generic.name)
        XCTAssertEqual(GenericHIDMapping.forDevice(identity(vid: 0x0F0D, pid: 0x0123, product: "HORIPAD for Nintendo Switch")).name, GenericHIDMapping.horipad.name)
        XCTAssertEqual(GenericHIDMapping.forDevice(identity()).name, GenericHIDMapping.generic.name)
    }

    // MARK: HORIPAD fixture

    func testFixtureDecodes() {
        XCTAssertEqual(HORIPADFixture.elements.count, 23)
    }

    func testHORIPADLayoutUsesNintendoLabels() {
        let layout = GenericHIDLayout.make(elements: HORIPADFixture.elements, mapping: .forDevice(HORIPADFixture.identity))
        let expected: [Int: ControllerButton] = [
            1: .y, 2: .b, 3: .a, 4: .x,
            5: .leftShoulder, 6: .rightShoulder, 7: .leftTrigger, 8: .rightTrigger,
            9: .options, 10: .menu, 11: .leftStickClick, 12: .rightStickClick,
            13: .home, 14: .namedGCElement("Capture")
        ]
        for (usage, button) in expected {
            XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 9, usage: usage)), .button(button), "button \(usage)")
        }
        XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 9, usage: 15)), .button(.namedGCElement("Button 15")))
        XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 1, usage: 0x39)), .hat)
        XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 1, usage: 0x30)), .stick(.left, .x))
        XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 1, usage: 0x31)), .stick(.left, .y))
        XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 1, usage: 0x32)), .stick(.right, .x))
        XCTAssertEqual(layout.role(for: HORIPADFixture.cookie(page: 1, usage: 0x35)), .stick(.right, .y))
        guard case .ignored = layout.role(for: HORIPADFixture.cookie(page: 0xFF00, usage: 0x20)) else {
            return XCTFail("vendor byte must be ignored")
        }
        XCTAssertNil(layout.role(for: 24), "output elements are not inputs")
        XCTAssertTrue(layout.hasHat)
        let ids = Set(layout.controls.map(\.id))
        for id in ["a", "b", "x", "y", "leftShoulder", "rightShoulder", "leftTrigger", "rightTrigger",
                   "options", "menu", "home", "gc:Capture", "leftStickClick", "rightStickClick",
                   "dpadUp", "dpadDown", "dpadLeft", "dpadRight"] {
            XCTAssertTrue(ids.contains(id), id)
        }
    }

    func testHORIPADButtonsHatAndSticksProduceEvents() {
        let layout = GenericHIDLayout.make(elements: HORIPADFixture.elements, mapping: .horipad)
        var state = GenericHIDState(layout: layout)
        let a = HORIPADFixture.cookie(page: 9, usage: 3)
        XCTAssertEqual(state.ingest(cookie: a, value: 1), [.button(.a, pressed: true)])
        XCTAssertEqual(state.ingest(cookie: a, value: 1), [], "repeat value is not a new edge")
        XCTAssertEqual(state.ingest(cookie: a, value: 0), [.button(.a, pressed: false)])

        let capture = HORIPADFixture.cookie(page: 9, usage: 14)
        XCTAssertEqual(state.ingest(cookie: capture, value: 1), [.button(.namedGCElement("Capture"), pressed: true)])

        let hat = HORIPADFixture.cookie(page: 1, usage: 0x39)
        XCTAssertEqual(state.ingest(cookie: hat, value: 0), [.button(.dpadUp, pressed: true)])
        XCTAssertEqual(state.ingest(cookie: hat, value: 1), [.button(.dpadRight, pressed: true)])
        XCTAssertEqual(state.ingest(cookie: hat, value: 2), [.button(.dpadUp, pressed: false)])
        XCTAssertEqual(state.ingest(cookie: hat, value: 8), [.button(.dpadRight, pressed: false)], "null state centers")

        let lx = HORIPADFixture.cookie(page: 1, usage: 0x30)
        let ly = HORIPADFixture.cookie(page: 1, usage: 0x31)
        guard case .stick(.left, let x, let y)? = state.ingest(cookie: lx, value: 255).first else {
            return XCTFail("left stick x")
        }
        XCTAssertEqual(x, 1, accuracy: 1e-9)
        XCTAssertEqual(y, 0)
        guard case .stick(.left, _, let up)? = state.ingest(cookie: ly, value: 0).first else {
            return XCTFail("left stick y")
        }
        XCTAssertEqual(up, 1, accuracy: 1e-9, "HID Y 0 is stick up")
        XCTAssertEqual(state.ingest(cookie: ly, value: 0), [], "unchanged axis is not resent")

        let ry = HORIPADFixture.cookie(page: 1, usage: 0x35)
        guard case .stick(.right, _, let down)? = state.ingest(cookie: ry, value: 255).first else {
            return XCTFail("right stick y")
        }
        XCTAssertEqual(down, -1, accuracy: 1e-9)

        let released = state.releaseAll()
        XCTAssertTrue(released.contains(.button(.namedGCElement("Capture"), pressed: false)))
        XCTAssertTrue(released.contains(.stick(.left, x: 0, y: 0)))
        XCTAssertTrue(released.contains(.stick(.right, x: 0, y: 0)))
        XCTAssertTrue(state.down.isEmpty)
    }

    func testUnknownCookieIsIgnored() {
        var state = GenericHIDState(layout: .make(elements: HORIPADFixture.elements, mapping: .horipad))
        XCTAssertEqual(state.ingest(cookie: 999, value: 1), [])
    }

    // MARK: Generic layouts

    func testXboxStyleHIDUsesRxRyForRightStickAndZRzAsTriggers() {
        let elements = [
            HIDElementDescriptor(cookie: 1, kind: .misc, usagePage: 1, usage: 0x30, logicalMin: -32768, logicalMax: 32767),
            HIDElementDescriptor(cookie: 2, kind: .misc, usagePage: 1, usage: 0x31, logicalMin: -32768, logicalMax: 32767),
            HIDElementDescriptor(cookie: 3, kind: .misc, usagePage: 1, usage: 0x33, logicalMin: -32768, logicalMax: 32767),
            HIDElementDescriptor(cookie: 4, kind: .misc, usagePage: 1, usage: 0x34, logicalMin: -32768, logicalMax: 32767),
            HIDElementDescriptor(cookie: 5, kind: .misc, usagePage: 1, usage: 0x32, logicalMin: 0, logicalMax: 1023),
            HIDElementDescriptor(cookie: 6, kind: .misc, usagePage: 1, usage: 0x35, logicalMin: 0, logicalMax: 1023),
            HIDElementDescriptor(cookie: 7, kind: .button, usagePage: 9, usage: 1, logicalMin: 0, logicalMax: 1)
        ]
        let layout = GenericHIDLayout.make(elements: elements, mapping: .generic)
        XCTAssertEqual(layout.role(for: 3), .stick(.right, .x))
        XCTAssertEqual(layout.role(for: 4), .stick(.right, .y))
        XCTAssertEqual(layout.role(for: 5), .trigger(.leftTrigger))
        XCTAssertEqual(layout.role(for: 6), .trigger(.rightTrigger))
        XCTAssertEqual(layout.role(for: 7), .button(.a))
        XCTAssertFalse(layout.hasHat)

        var state = GenericHIDState(layout: layout)
        XCTAssertEqual(state.ingest(cookie: 6, value: 200), [], "below press threshold")
        XCTAssertEqual(state.ingest(cookie: 6, value: 300), [.button(.rightTrigger, pressed: true)])
        XCTAssertEqual(state.ingest(cookie: 6, value: 150), [], "hysteresis holds")
        XCTAssertEqual(state.ingest(cookie: 6, value: 100), [.button(.rightTrigger, pressed: false)])
    }

    func testDirectInputStyleUsesZRzAsRightStickAndGenericButtonNames() {
        let elements = [
            HIDElementDescriptor(cookie: 1, kind: .misc, usagePage: 1, usage: 0x32, logicalMin: 0, logicalMax: 255),
            HIDElementDescriptor(cookie: 2, kind: .misc, usagePage: 1, usage: 0x35, logicalMin: 0, logicalMax: 255),
            HIDElementDescriptor(cookie: 3, kind: .button, usagePage: 9, usage: 20, logicalMin: 0, logicalMax: 1),
            HIDElementDescriptor(cookie: 4, kind: .misc, usagePage: 1, usage: 0x39, logicalMin: 1, logicalMax: 4),
            HIDElementDescriptor(cookie: 5, kind: .misc, usagePage: 1, usage: 0x39, logicalMin: 0, logicalMax: 7)
        ]
        let layout = GenericHIDLayout.make(elements: elements, mapping: .generic)
        XCTAssertEqual(layout.role(for: 1), .stick(.right, .x))
        XCTAssertEqual(layout.role(for: 2), .stick(.right, .y))
        XCTAssertEqual(layout.role(for: 3), .button(.namedGCElement("Button 20")))
        XCTAssertEqual(layout.role(for: 4), .hat)
        guard case .ignored = layout.role(for: 5) else { return XCTFail("second hat is a duplicate") }

        var state = GenericHIDState(layout: layout)
        XCTAssertEqual(state.ingest(cookie: 4, value: 2), [.button(.dpadRight, pressed: true)], "4-way hat, min 1")
        XCTAssertEqual(state.ingest(cookie: 4, value: 0), [.button(.dpadRight, pressed: false)], "below range is centered")
    }

    func testHatWithOddRangeAndFlatAxisAreIgnored() {
        let elements = [
            HIDElementDescriptor(cookie: 1, kind: .misc, usagePage: 1, usage: 0x39, logicalMin: 0, logicalMax: 15),
            HIDElementDescriptor(cookie: 2, kind: .misc, usagePage: 1, usage: 0x30, logicalMin: 0, logicalMax: 0)
        ]
        let layout = GenericHIDLayout.make(elements: elements, mapping: .generic)
        guard case .ignored = layout.role(for: 1) else { return XCTFail("16-position hat") }
        guard case .ignored = layout.role(for: 2) else { return XCTFail("flat axis") }
    }

    // MARK: Decode helpers

    func testDecodeHelpers() {
        XCTAssertEqual(GenericHIDDecode.axis(0, min: 0, max: 255, invert: false), -1)
        XCTAssertEqual(GenericHIDDecode.axis(255, min: 0, max: 255, invert: false), 1)
        XCTAssertEqual(GenericHIDDecode.axis(999, min: 0, max: 255, invert: true), -1, "clamped then inverted")
        XCTAssertEqual(GenericHIDDecode.axis(5, min: 3, max: 3, invert: false), 0)
        XCTAssertEqual(GenericHIDDecode.trigger(512, min: 0, max: 1024), 0.5)
        XCTAssertEqual(GenericHIDDecode.hat(7, min: 0, max: 7), [.dpadUp, .dpadLeft])
        XCTAssertEqual(GenericHIDDecode.hat(-1, min: 0, max: 7), [])
        XCTAssertEqual(GenericHIDDecode.stickRegion(x: 0.1, y: -0.2), "center")
        XCTAssertEqual(GenericHIDDecode.stickRegion(x: 0.9, y: 0.2), "right")
        XCTAssertEqual(GenericHIDDecode.stickRegion(x: -0.2, y: -0.8), "down")
        XCTAssertEqual(HIDElementDescriptor.kind(forIOHIDElementType: 2), .button)
        XCTAssertEqual(HIDElementDescriptor.kind(forIOHIDElementType: 3), .axis)
        XCTAssertEqual(HIDElementDescriptor.kind(forIOHIDElementType: 1), .misc)
        XCTAssertEqual(HIDElementDescriptor.kind(forIOHIDElementType: 129), .other)
    }

    // MARK: Devices chip highlight

    func testChipLookupLightsUpCaptureAndOtherNonstandardNames() {
        let capture = ControllerButton.namedGCElement("Capture")
        XCTAssertEqual(ControllerButton.matchingChipName("Capture"), capture)
        XCTAssertEqual(
            ControllerButton.matchingChipName("Capture", pressedIDs: [capture.id]),
            capture
        )
        XCTAssertTrue(
            Set([capture.id]).contains(ControllerButton.matchingChipName("Capture", pressedIDs: [capture.id]).id)
        )

        let extra = ControllerButton.namedGCElement("Button 15")
        XCTAssertEqual(ControllerButton.matchingChipName("Button 15", pressedIDs: [extra.id]), extra)
        XCTAssertEqual(ControllerButton.matchingChipName("gc:Button 15"), extra)
    }

    func testChipLookupStillMatchesCatalogNames() {
        XCTAssertEqual(ControllerButton.matchingChipName("A / Cross"), .a)
        XCTAssertEqual(ControllerButton.matchingChipName("Home", pressedIDs: [ControllerButton.home.id]), .home)
        XCTAssertEqual(ControllerButton.matchingChipName("Left Stick Up"), .leftStickUp)
        XCTAssertEqual(ControllerButton.matchingChipName("ZL / LT"), .leftTrigger)
        XCTAssertEqual(ControllerButton.matchingChipName("a"), .a)
    }

    func testChipLookupPrefersThePressedIDWhenDisplayNamesCollide() {
        // A custom id whose display name is the raw id must still highlight, and
        // must not be rewritten as gc:…
        let custom = ControllerButton(id: "paddle")
        XCTAssertEqual(
            ControllerButton.matchingChipName("paddle", pressedIDs: [custom.id]),
            custom
        )
    }
}
