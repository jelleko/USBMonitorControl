
import Foundation
import IOKit
import IOKit.hid

@MainActor
final class HIDMonitorManager {

    private var manager: IOHIDManager?
    private var retainedDevices: [String: IOHIDDevice] = [:]

    // MARK: - Monitor discovery

    func discoverMonitors() throws -> [MonitorDevice] {

        if let oldManager = manager {
            IOHIDManagerClose(
                oldManager,
                IOOptionBits(kIOHIDOptionsTypeNone)
            )
            manager = nil
        }

        retainedDevices.removeAll()

        let hidManager = IOHIDManagerCreate(
            kCFAllocatorDefault,
            IOOptionBits(kIOHIDOptionsTypeNone)
        )

        IOHIDManagerSetDeviceMatching(hidManager, nil)

        let openResult = IOHIDManagerOpen(
            hidManager,
            IOOptionBits(kIOHIDOptionsTypeNone)
        )

        guard openResult == kIOReturnSuccess else {
            throw HIDError.managerOpen(openResult)
        }

        manager = hidManager

        guard let deviceSet = IOHIDManagerCopyDevices(hidManager) else {
            return []
        }

        let devices = (deviceSet as NSSet).allObjects as! [IOHIDDevice]

        var found: [MonitorDevice] = []

        for device in devices {

            guard isMonitor(device) else {
                continue
            }

            let vendor = intProperty(device, kIOHIDVendorIDKey)
            let product = intProperty(device, kIOHIDProductIDKey)
            let version = intProperty(device, kIOHIDVersionNumberKey)
            let location = intProperty(device, kIOHIDLocationIDKey)

            let serial = stringProperty(device, kIOHIDSerialNumberKey)
            let manufacturer = stringProperty(device, kIOHIDManufacturerKey)
            let productName = stringProperty(device, kIOHIDProductKey)

            let name = productName.isEmpty
                ? (manufacturer.isEmpty ? "USB HID Monitor" : manufacturer)
                : productName

            let key = "\(vendor):\(product):\(location):\(serial)"

            retainedDevices[key] = device

            found.append(
                MonitorDevice(
                    id: key,
                    name: name,
                    vendorID: vendor,
                    productID: product,
                    version: version,
                    locationID: location,
                    serialNumber: serial,
                    manufacturer: manufacturer,
                    product: productName,
                    device: device
                )
            )
        }

        return found.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
    }

    // MARK: - HID report type

    private func hidReportType(
        for element: IOHIDElement
    ) -> IOHIDReportType? {

        switch IOHIDElementGetType(element) {

        case kIOHIDElementTypeInput_Misc,
             kIOHIDElementTypeInput_Button,
             kIOHIDElementTypeInput_Axis,
             kIOHIDElementTypeInput_ScanCodes:

            return kIOHIDReportTypeInput

        case kIOHIDElementTypeOutput:

            return kIOHIDReportTypeOutput

        case kIOHIDElementTypeFeature:

            return kIOHIDReportTypeFeature

        default:
            return nil
        }
    }

    // MARK: - Enumerate controls

    func controls(for monitor: MonitorDevice) -> [MonitorControl] {

        guard let elements = IOHIDDeviceCopyMatchingElements(
            monitor.device,
            nil,
            IOOptionBits(kIOHIDOptionsTypeNone)
        ) else {
            return []
        }

        let array = elements as NSArray

        var result: [MonitorControl] = []
        var fieldCounters: [String: Int] = [:]

        for case let element as IOHIDElement in array {

            let page = Int(IOHIDElementGetUsagePage(element))

            guard page == 0x82 || page == 0x80 else {
                continue
            }

            let usage = Int(IOHIDElementGetUsage(element))
            let reportID = Int(IOHIDElementGetReportID(element))

            guard let reportType = hidReportType(for: element) else {
                continue
            }

            if MonitorControlNames.isHidden(
                usage,
                vendor: monitor.vendorID
            ) {
                continue
            }

            let key = "\(reportType)-\(reportID)"

            let index = fieldCounters[key, default: 0]
            fieldCounters[key] = index + 1

            let cookie = Int(IOHIDElementGetCookie(element))

            let control = MonitorControl(
                id: "\(key)-\(cookie)",
                element: element,
                usage: usage,
                reportID: reportID,
                reportType: reportType,
                logicalMin: Int(IOHIDElementGetLogicalMin(element)),
                logicalMax: Int(IOHIDElementGetLogicalMax(element)),
                fieldIndex: index,
                usageIndex: 0,
                value: read(
                    element: element,
                    from: monitor.device
                )
            )

            result.append(control)
        }

        return result.sorted {

            if reportSortValue($0.reportType) != reportSortValue($1.reportType) {
                return reportSortValue($0.reportType) <
                    reportSortValue($1.reportType)
            }

            if $0.usage != $1.usage {
                return $0.usage < $1.usage
            }

            return $0.reportID < $1.reportID
        }
    }

    private func reportSortValue(_ type: IOHIDReportType) -> Int {
        switch type {
        case kIOHIDReportTypeInput: return 0
        case kIOHIDReportTypeOutput: return 1
        case kIOHIDReportTypeFeature: return 2
        default: return 3
        }
    }

    // MARK: - Read HID value

    func read(
        element: IOHIDElement,
        from device: IOHIDDevice
    ) -> Int? {

        // Create a temporary value to initialize the non-optional
        // unmanaged output pointer required by this SDK.

        let seed = IOHIDValueCreateWithIntegerValue(
            kCFAllocatorDefault,
            element,
            0,
            0
        )

        var valueRef = Unmanaged.passUnretained(seed)

        let result = IOHIDDeviceGetValue(
            device,
            element,
            &valueRef
        )

        guard result == kIOReturnSuccess else {
            return nil
        }

        let value = valueRef.takeUnretainedValue()

        return Int(IOHIDValueGetIntegerValue(value))
    }

    // MARK: - Write HID value

    func write(
        _ newValue: Int,
        to control: MonitorControl,
        on monitor: MonitorDevice
    ) throws {

        guard control.canWrite else {
            throw HIDError.readOnly
        }

        guard newValue >= control.logicalMin &&
              newValue <= control.logicalMax else {

            throw HIDError.outOfRange(
                min: control.logicalMin,
                max: control.logicalMax
            )
        }

        let value = IOHIDValueCreateWithIntegerValue(
            kCFAllocatorDefault,
            control.element,
            0,
            CFIndex(newValue)
        )

        let result = IOHIDDeviceSetValue(
            monitor.device,
            control.element,
            value
        )

        guard result == kIOReturnSuccess else {
            throw HIDError.writeFailed(result)
        }
    }

    // MARK: - Monitor detection

    private func isMonitor(_ device: IOHIDDevice) -> Bool {

        guard let elements = IOHIDDeviceCopyMatchingElements(
            device,
            nil,
            IOOptionBits(kIOHIDOptionsTypeNone)
        ) else {
            return false
        }

        for case let element as IOHIDElement in (elements as NSArray) {

            let page = IOHIDElementGetUsagePage(element)
            let type = IOHIDElementGetType(element)

            if page == 0x82 {
                return true
            }

            if page == 0x80 &&
               type == kIOHIDElementTypeCollection {
                return true
            }
        }

        let page = intProperty(
            device,
            kIOHIDPrimaryUsagePageKey
        )

        return page == 0x80
    }

    // MARK: - Device properties

    private func intProperty(
        _ device: IOHIDDevice,
        _ key: String
    ) -> Int {

        (
            IOHIDDeviceGetProperty(
                device,
                key as CFString
            ) as? NSNumber
        )?.intValue ?? 0
    }

    private func stringProperty(
        _ device: IOHIDDevice,
        _ key: String
    ) -> String {

        IOHIDDeviceGetProperty(
            device,
            key as CFString
        ) as? String ?? ""
    }
}

// MARK: - Errors

enum HIDError: LocalizedError {

    case managerOpen(IOReturn)
    case readOnly
    case outOfRange(min: Int, max: Int)
    case writeFailed(IOReturn)

    var errorDescription: String? {

        switch self {

        case .managerOpen(let code):
            return "Could not open HID manager: \(code)"

        case .readOnly:
            return "This HID control is read-only."

        case .outOfRange(let min, let max):
            return "Value must be between \(min) and \(max)."

        case .writeFailed(let code):
            return "Writing to monitor failed: \(code)"
        }
    }
}
