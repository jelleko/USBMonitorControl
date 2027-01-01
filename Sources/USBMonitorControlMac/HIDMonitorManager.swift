
import Foundation
import IOKit
import IOKit.hid

@MainActor
final class HIDMonitorManager {

    private var manager: IOHIDManager?
    private var retainedDevices: [String: IOHIDDevice] = [:]

    private var mainRunLoop: CFRunLoop? {
        CFRunLoopGetMain()
    }

    private let runLoopMode: CFString =
        CFRunLoopMode.defaultMode!.rawValue

    // MARK: - Manager lifecycle

    private func createManager() throws {
        guard let runLoop = mainRunLoop else {
            throw HIDError.runLoopUnavailable
        }

        let hidManager = IOHIDManagerCreate(
            kCFAllocatorDefault,
            IOOptionBits(kIOHIDOptionsTypeNone)
        )

        let matching: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey as String: 0x82],
            [kIOHIDDeviceUsagePageKey as String: 0x80]
        ]

        IOHIDManagerSetDeviceMatchingMultiple(
            hidManager,
            matching as CFArray
        )

        IOHIDManagerScheduleWithRunLoop(
            hidManager,
            runLoop,
            runLoopMode
        )

        let result = IOHIDManagerOpen(
            hidManager,
            IOOptionBits(kIOHIDOptionsTypeNone)
        )

        guard result == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(
                hidManager,
                runLoop,
                runLoopMode
            )

            throw HIDError.managerOpen(result)
        }

        manager = hidManager
    }

    private func ensureManager() throws {
        guard manager == nil else { return }
        try createManager()
    }

    private func rebuildManager() throws {
        guard let runLoop = mainRunLoop else {
            throw HIDError.runLoopUnavailable
        }

        if let oldManager = manager {
            IOHIDManagerUnscheduleFromRunLoop(
                oldManager,
                runLoop,
                runLoopMode
            )

            IOHIDManagerClose(
                oldManager,
                IOOptionBits(kIOHIDOptionsTypeNone)
            )
        }

        manager = nil
        retainedDevices.removeAll()

        try createManager()
    }

    // MARK: - Monitor discovery

    func discoverMonitors() throws -> [MonitorDevice] {
        try ensureManager()

        guard let manager,
              let deviceSet = IOHIDManagerCopyDevices(manager) else {
            retainedDevices.removeAll()
            return []
        }

        let devices = (deviceSet as NSSet).allObjects as! [IOHIDDevice]

        var found: [MonitorDevice] = []
        var currentDevices: [String: IOHIDDevice] = [:]

        for device in devices {
            guard isMonitor(device) else { continue }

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

            let key = deviceKey(
                vendor: vendor,
                product: product,
                location: location,
                serial: serial
            )

            currentDevices[key] = device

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

        retainedDevices = currentDevices

        return found.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
    }

    private func deviceKey(
        vendor: Int,
        product: Int,
        location: Int,
        serial: String
    ) -> String {
        "\(vendor):\(product):\(location):\(serial)"
    }

    private func key(for monitor: MonitorDevice) -> String {
        deviceKey(
            vendor: monitor.vendorID,
            product: monitor.productID,
            location: monitor.locationID,
            serial: monitor.serialNumber
        )
    }

    // MARK: - Resolve current device

    private func currentDevice(
        for monitor: MonitorDevice
    ) -> IOHIDDevice? {

        guard let manager,
              let deviceSet = IOHIDManagerCopyDevices(manager) else {
            return nil
        }

        let wantedKey = key(for: monitor)
        let devices = (deviceSet as NSSet).allObjects as! [IOHIDDevice]

        guard let device = devices.first(where: {
            let vendor = intProperty($0, kIOHIDVendorIDKey)
            let product = intProperty($0, kIOHIDProductIDKey)
            let location = intProperty($0, kIOHIDLocationIDKey)
            let serial = stringProperty($0, kIOHIDSerialNumberKey)

            return deviceKey(
                vendor: vendor,
                product: product,
                location: location,
                serial: serial
            ) == wantedKey
        }) else {
            return nil
        }

        retainedDevices[wantedKey] = device
        return device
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

        guard let device = currentDevice(for: monitor),
              let elements = IOHIDDeviceCopyMatchingElements(
                device,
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
                value: read(element: element, from: device)
            )

            result.append(control)
        }

        return result.sorted {

            if reportSortValue($0.reportType)
                != reportSortValue($1.reportType) {
                return reportSortValue($0.reportType)
                    < reportSortValue($1.reportType)
            }

            if $0.usage != $1.usage {
                return $0.usage < $1.usage
            }

            return $0.reportID < $1.reportID
        }
    }

    private func reportSortValue(
        _ type: IOHIDReportType
    ) -> Int {

        switch type {
        case kIOHIDReportTypeInput: return 0
        case kIOHIDReportTypeOutput: return 1
        case kIOHIDReportTypeFeature: return 2
        default: return 3
        }
    }

    // MARK: - Resolve current element

    private func currentElement(
        for control: MonitorControl,
        on device: IOHIDDevice
    ) -> IOHIDElement? {

        guard let elements = IOHIDDeviceCopyMatchingElements(
            device,
            nil,
            IOOptionBits(kIOHIDOptionsTypeNone)
        ) else {
            return nil
        }

        for case let element as IOHIDElement in (elements as NSArray) {

            guard Int(IOHIDElementGetCookie(element))
                    == Int(IOHIDElementGetCookie(control.element)),
                  Int(IOHIDElementGetUsage(element)) == control.usage,
                  Int(IOHIDElementGetReportID(element)) == control.reportID,
                  hidReportType(for: element) == control.reportType else {
                continue
            }

            return element
        }

        return nil
    }

    // MARK: - Read HID value

    func read(
        element: IOHIDElement,
        from device: IOHIDDevice
    ) -> Int? {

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

        return Int(
            IOHIDValueGetIntegerValue(
                valueRef.takeUnretainedValue()
            )
        )
    }

    func read(
        control: MonitorControl,
        on monitor: MonitorDevice
    ) -> Int? {

        guard let device = currentDevice(for: monitor),
              let element = currentElement(
                for: control,
                on: device
              ) else {
            return nil
        }

        return read(element: element, from: device)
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

        do {
            try writeOnce(
                newValue,
                to: control,
                on: monitor
            )
            return
        } catch {
            // Rebuild and retry once.
        }

        try rebuildManager()

        guard currentDevice(for: monitor) != nil else {
            throw HIDError.deviceUnavailable
        }

        try writeOnce(
            newValue,
            to: control,
            on: monitor
        )
    }

    private func writeOnce(
        _ newValue: Int,
        to control: MonitorControl,
        on monitor: MonitorDevice
    ) throws {

        guard let device = currentDevice(for: monitor) else {
            throw HIDError.deviceUnavailable
        }

        guard let element = currentElement(
            for: control,
            on: device
        ) else {
            throw HIDError.elementUnavailable
        }

        let value = IOHIDValueCreateWithIntegerValue(
            kCFAllocatorDefault,
            element,
            0,
            CFIndex(newValue)
        )

        let result = IOHIDDeviceSetValue(
            device,
            element,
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
    case runLoopUnavailable
    case readOnly
    case outOfRange(min: Int, max: Int)
    case writeFailed(IOReturn)
    case deviceUnavailable
    case elementUnavailable

    var errorDescription: String? {

        switch self {

        case .managerOpen(let code):
            return "Could not open HID manager: \(code)"

        case .runLoopUnavailable:
            return "Could not access the main run loop."

        case .readOnly:
            return "This HID control is read-only."

        case .outOfRange(let min, let max):
            return "Value must be between \(min) and \(max)."

        case .writeFailed(let code):
            return "Writing to monitor failed: \(code)"

        case .deviceUnavailable:
            return "The USB monitor is not currently connected."

        case .elementUnavailable:
            return "The HID control is no longer available. Refresh the monitor controls."
        }
    }
}
