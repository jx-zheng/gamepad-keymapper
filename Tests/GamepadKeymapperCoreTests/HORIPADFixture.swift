import Foundation
@testable import GamepadKeymapperCore

/// HORIPAD element dump in the same JSON shape the app logs on attach
/// (`generic HID elements json=…`, category `generic-hid`).
///
/// Built from the published HORIPAD for Nintendo Switch report descriptor (16 one-bit buttons,
/// a 4-bit hat 0…7 with a null state, X/Y/Z/Rz 0…255, one vendor byte, an 8-byte output).
/// Replace with the line recorded from a real unit when one is captured; the tests do not
/// depend on the exact cookie numbers.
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
      {"cookie":2,"kind":"button","usagePage":9,"usage":1,"logicalMin":0,"logicalMax":1},
      {"cookie":3,"kind":"button","usagePage":9,"usage":2,"logicalMin":0,"logicalMax":1},
      {"cookie":4,"kind":"button","usagePage":9,"usage":3,"logicalMin":0,"logicalMax":1},
      {"cookie":5,"kind":"button","usagePage":9,"usage":4,"logicalMin":0,"logicalMax":1},
      {"cookie":6,"kind":"button","usagePage":9,"usage":5,"logicalMin":0,"logicalMax":1},
      {"cookie":7,"kind":"button","usagePage":9,"usage":6,"logicalMin":0,"logicalMax":1},
      {"cookie":8,"kind":"button","usagePage":9,"usage":7,"logicalMin":0,"logicalMax":1},
      {"cookie":9,"kind":"button","usagePage":9,"usage":8,"logicalMin":0,"logicalMax":1},
      {"cookie":10,"kind":"button","usagePage":9,"usage":9,"logicalMin":0,"logicalMax":1},
      {"cookie":11,"kind":"button","usagePage":9,"usage":10,"logicalMin":0,"logicalMax":1},
      {"cookie":12,"kind":"button","usagePage":9,"usage":11,"logicalMin":0,"logicalMax":1},
      {"cookie":13,"kind":"button","usagePage":9,"usage":12,"logicalMin":0,"logicalMax":1},
      {"cookie":14,"kind":"button","usagePage":9,"usage":13,"logicalMin":0,"logicalMax":1},
      {"cookie":15,"kind":"button","usagePage":9,"usage":14,"logicalMin":0,"logicalMax":1},
      {"cookie":16,"kind":"button","usagePage":9,"usage":15,"logicalMin":0,"logicalMax":1},
      {"cookie":17,"kind":"button","usagePage":9,"usage":16,"logicalMin":0,"logicalMax":1},
      {"cookie":18,"kind":"misc","usagePage":1,"usage":57,"logicalMin":0,"logicalMax":7},
      {"cookie":19,"kind":"misc","usagePage":1,"usage":48,"logicalMin":0,"logicalMax":255},
      {"cookie":20,"kind":"misc","usagePage":1,"usage":49,"logicalMin":0,"logicalMax":255},
      {"cookie":21,"kind":"misc","usagePage":1,"usage":50,"logicalMin":0,"logicalMax":255},
      {"cookie":22,"kind":"misc","usagePage":1,"usage":53,"logicalMin":0,"logicalMax":255},
      {"cookie":23,"kind":"misc","usagePage":65280,"usage":32,"logicalMin":0,"logicalMax":255},
      {"cookie":24,"kind":"other","usagePage":65280,"usage":9761,"logicalMin":0,"logicalMax":255}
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
