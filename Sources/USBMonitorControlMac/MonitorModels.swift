import Foundation
import IOKit.hid

struct MonitorDevice: Identifiable, Hashable {
    let id: String
    let name: String
    let vendorID: Int
    let productID: Int
    let version: Int
    let locationID: Int
    let serialNumber: String
    let manufacturer: String
    let product: String
    let device: IOHIDDevice

    static func == (lhs: MonitorDevice, rhs: MonitorDevice) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var usbID: String { String(format: "%04x:%04x", vendorID, productID) }
    var versionText: String { String(format: "%d.%02d", version >> 8, version & 0xff) }
}

struct MonitorControl: Identifiable {
    let id: String
    let element: IOHIDElement
    let usage: Int
    let reportID: Int
    let reportType: IOHIDReportType
    let logicalMin: Int
    let logicalMax: Int
    let fieldIndex: Int
    let usageIndex: Int
    var value: Int?

    var typeName: String {
        switch reportType {
        case kIOHIDReportTypeInput: return "INPUT"
        case kIOHIDReportTypeOutput: return "OUTPUT"
        case kIOHIDReportTypeFeature: return "FEATURE"
        default: return "UNKNOWN"
        }
    }

    var canRead: Bool {
        reportType == kIOHIDReportTypeInput ||
        reportType == kIOHIDReportTypeFeature
    }

    // Dit betekent dat het reporttype schrijven toestaat.
    // Het betekent niet dat de monitor de write accepteert.
    var canWrite: Bool {
        reportType == kIOHIDReportTypeOutput ||
        reportType == kIOHIDReportTypeFeature
    }

    var hasValidRange: Bool {
        logicalMax > logicalMin
    }

    var canEdit: Bool {
        canWrite && hasValidRange
    }

    var writeStatus: String {
        if !canWrite {
            return "Read only"
        }

        if !hasValidRange {
            return "No writable range"
        }

        return "Write candidate"
    }

    var isValueInRange: (Int) -> Bool {
        { value in
            value >= logicalMin && value <= logicalMax
        }
    }
}


enum MonitorControlNames {
    static let generic: [Int: String] = [
        0x01:"Degauss", 0x10:"Brightness", 0x12:"Contrast", 0x16:"Red Video Gain",
        0x18:"Green Video Gain", 0x1a:"Blue Video Gain", 0x1c:"Focus", 0x20:"Horizontal Position",
        0x22:"Horizontal Size", 0x24:"Horizontal Pincushion", 0x26:"Horizontal Pincushion Balance",
        0x28:"Horizontal Misconvergence", 0x2a:"Horizontal Linearity", 0x2c:"Horizontal Linearity Balance",
        0x30:"Vertical Position", 0x32:"Vertical Size", 0x34:"Vertical Pincushion",
        0x36:"Vertical Pincushion Balance", 0x38:"Vertical Misconvergence", 0x3a:"Vertical Linearity",
        0x3c:"Vertical Linearity Balance", 0x40:"Parallelogram Balance", 0x42:"Trapezoidal Distortion",
        0x44:"Tilt / Rotation", 0x46:"Top Corner Distortion", 0x48:"Top Corner Distortion Balance",
        0x4a:"Bottom Corner Distortion", 0x4c:"Bottom Corner Distortion Balance", 0x56:"Horizontal Moire",
        0x58:"Vertical Moire", 0x5e:"Input Level Select", 0x60:"Input Source Select",
        0x6c:"Red Video Black Level", 0x6e:"Green Video Black Level", 0x70:"Blue Video Black Level",
        0xa2:"Auto Size Center", 0xa4:"Horizontal Sync Polarity", 0xa6:"Vertical Sync Polarity",
        0xaa:"Screen Orientation", 0xac:"Horizontal Frequency", 0xae:"Vertical Frequency",
        0xb0:"Settings", 0xca:"On Screen Display", 0xd4:"Stereo Mode"
    ]
    static let samsung: [Int: String] = [
        0x54:"Color Temperature", 0xa1:"Highlight Zone Horizontal Position",
        0xa2:"Highlight Zone Vertical Position", 0xa3:"Highlight Zone Horizontal Size",
        0xa4:"Highlight Zone Vertical Size", 0xa5:"Highlight Zone Contrast",
        0xa6:"Highlight Zone Red", 0xa7:"Highlight Zone Green", 0xa8:"Highlight Zone Blue",
        0xa9:"Highlight Zone Sharpness", 0xaa:"Red Video Custom Value", 0xab:"Green Video Custom Value",
        0xaf:"Blue Video Custom Value", 0xc6:"Settings Management", 0xd8:"Horizontal Size",
        0xdc:"Highlight Zone / OSD Control", 0xee:"Vertical Focus", 0xf0:"Unknown"
    ]
    static let eizo: [Int: String] = [
        0x01:"Color Temperature", 0x05:"Mode", 0x20:"Contrast", 0x21:"Brightness",
        0x22:"Red Gain", 0x23:"Green Gain", 0x24:"Blue Gain", 0x25:"Red Black",
        0x26:"Green Black", 0x27:"Blue Black", 0x3a:"Brightness", 0x3b:"Red Gain",
        0x3c:"Green Gain", 0x3d:"Blue Gain", 0xc3:"Mode", 0xc7:"OutlineEnhancer",
        0xd4:"Gamma", 0xd6:"Color Temperature", 0xd7:"Saturation", 0xd8:"Hue", 0xfd:"ContrastEnhancer"
    ]
    static let apple: [Int: String] = [
        0xd6:"Power State", 0xe1:"Buttons Control", 0xe7:"Buttons Mask", 0xe8:"Power Button as Sleep"
    ]
    static let hiddenSamsung: Set<Int> = [0x1c,0x34,0x36,0x92,0x94,0x96,0x98,0x9c,0x9e,0xb6,0xb7,0xb8,0xb9,0xba,0xbb,0xbc,0xbd,0xbe,0xbf,0xf5]
    static let hiddenApple: Set<Int> = [0xe3,0xe4,0xe6]

    static func name(for usage: Int, vendor: Int) -> String {
        let vendorTable: [Int: String]
        switch vendor {
        case 0x0419: vendorTable = samsung
        case 0x056d: vendorTable = eizo
        case 0x05ac: vendorTable = apple
        default: vendorTable = [:]
        }
        return vendorTable[usage] ?? generic[usage] ?? "Unknown control"
    }

    static func isHidden(_ usage: Int, vendor: Int) -> Bool {
        switch vendor {
        case 0x0419: return hiddenSamsung.contains(usage)
        case 0x05ac: return hiddenApple.contains(usage)
        default: return false
        }
    }
}
