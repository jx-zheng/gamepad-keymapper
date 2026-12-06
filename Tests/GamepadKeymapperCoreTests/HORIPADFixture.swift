import Foundation
@testable import GamepadKeymapperCore

/// HORIPAD element dump in the same JSON shape the app logs on attach
/// (`generic HID elements json=…`, category `generic-hid`).
///
/// Recorded from a HORIPAD S (vid=0x0F0D pid=0x00C1, Generic Desktop GamePad)
/// attached over USB on 6 Dec 2026. The device exposes buttons 1–14, an 8-way
/// hat 0…7, and X/Y/Z/Rz 0…255. Cookies are 4–22.
enum HORIPADFixture {
    static let identity = HIDDeviceIdentity(
        vendorID: 0x0F0D,
        productID: 0x00C1,
        product: "HORIPAD S",
        manufacturer: "HORI CO.,LTD.",
        primaryUsagePage: 0x01,
        primaryUsage: 0x05
    )

    static let json = """
    [
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":1,"cookie":4},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":2,"cookie":5},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":3,"cookie":6},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":4,"cookie":7},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":5,"cookie":8},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":6,"cookie":9},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":7,"cookie":10},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":8,"cookie":11},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":9,"cookie":12},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":10,"cookie":13},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":11,"cookie":14},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":12,"cookie":15},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":13,"cookie":16},
      {"logicalMax":1,"logicalMin":0,"usagePage":9,"kind":"button","usage":14,"cookie":17},
      {"logicalMax":7,"logicalMin":0,"usagePage":1,"kind":"misc","usage":57,"cookie":18},
      {"logicalMax":255,"logicalMin":0,"usagePage":1,"kind":"misc","usage":48,"cookie":19},
      {"logicalMax":255,"logicalMin":0,"usagePage":1,"kind":"misc","usage":49,"cookie":20},
      {"logicalMax":255,"logicalMin":0,"usagePage":1,"kind":"misc","usage":50,"cookie":21},
      {"logicalMax":255,"logicalMin":0,"usagePage":1,"kind":"misc","usage":53,"cookie":22}
    ]
    """

    static var elements: [HIDElementDescriptor] {
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode([HIDElementDescriptor].self, from: Data(json.utf8))
    }

    static func cookie(page: Int, usage: Int) -> UInt32 {
        elements.first { $0.usagePage == page && $0.usage == usage && $0.kind != .other }!.cookie
    }
}
