import Foundation
import IOKit
import IOKit.hid

@MainActor
final class HIDMonitorManager {

    private var manager: IOHIDManager?
    private var retainedDevices: [String: IOHIDDevice] = [:]
    private var descriptorLoggedDevices: Set<String> = []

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
        descriptorLoggedDevices.removeAll()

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

    // MARK: - HID value decoding

    private func decodedValue(
        _ rawValue: Int,
        for element: IOHIDElement
    ) -> Int {

        let page = Int(IOHIDElementGetUsagePage(element))
        let usage = Int(IOHIDElementGetUsage(element))

        // Alleen de brightness-control op usage page 0x82
        // heeft in de onderzochte LG-descriptor een exponent.
        guard page == 0x82, usage == 0x10 else {
            return rawValue
        }

        var exponent = Int(
            IOHIDElementGetUnitExponent(element)
        )

        // Normaliseer een eventueel unsigned 4-bit exponent.
        if exponent >= 8 && exponent <= 15 {
            exponent -= 16
        }

        // Ongeldige of onverwachte exponent: geen conversie.
        guard (-6...6).contains(exponent) else {
            return rawValue
        }

        guard exponent != 0 else {
            return rawValue
        }

        let multiplier = pow(10.0, Double(exponent))
        let decoded = Double(rawValue) * multiplier

        guard decoded.isFinite,
              decoded >= Double(Int.min),
              decoded <= Double(Int.max) else {
            return rawValue
        }

        return Int(decoded.rounded())
    }

    private func unitExponent(
        for element: IOHIDElement
    ) -> Int {

        var exponent = Int(
            IOHIDElementGetUnitExponent(element)
        )

        if exponent >= 8 && exponent <= 15 {
            exponent -= 16
        }

        return exponent
    }

    // MARK: - Direct HID report reading

    private func readReport(
        type: IOHIDReportType,
        reportID: Int,
        from device: IOHIDDevice
    ) -> (status: IOReturn, bytes: [UInt8]) {

        var buffer = [UInt8](repeating: 0, count: 64)
        var length = CFIndex(buffer.count)

        let result = buffer.withUnsafeMutableBufferPointer { pointer in

            guard let baseAddress = pointer.baseAddress else {
                return IOReturn(kIOReturnBadArgument)
            }

            return IOHIDDeviceGetReport(
                device,
                type,
                CFIndex(reportID),
                baseAddress,
                &length
            )
        }

        guard result == kIOReturnSuccess else {
            return (result, [])
        }

        let safeLength = max(
            0,
            min(Int(length), buffer.count)
        )

        return (
            result,
            Array(buffer.prefix(safeLength))
        )
    }

    private func readInputReport(
        reportID: Int,
        from device: IOHIDDevice
    ) -> (status: IOReturn, bytes: [UInt8]) {

        readReport(
            type: kIOHIDReportTypeInput,
            reportID: reportID,
            from: device
        )
    }

    private func readFeatureReport(
        reportID: Int,
        from device: IOHIDDevice
    ) -> (status: IOReturn, bytes: [UInt8]) {

        readReport(
            type: kIOHIDReportTypeFeature,
            reportID: reportID,
            from: device
        )
    }

    // MARK: - Report logging

    private func logReport(
        label: String,
        reportID: Int,
        type: IOHIDReportType,
        from device: IOHIDDevice
    ) {

        let report = readReport(
            type: type,
            reportID: reportID,
            from: device
        )

        let hex = report.bytes.map {
            String(format: "%02X", $0)
        }.joined(separator: " ")

        print("""

        ========================================
        \(label)
        ========================================
        Report ID: \(reportID)
        Report type: \(type)
        Status: \(report.status)
        Bytes: \(report.bytes)
        Hex: \(hex)
        ========================================

        """)
    }

    private func logFeatureReport(
        label: String,
        reportID: Int,
        from device: IOHIDDevice
    ) {

        logReport(
            label: label,
            reportID: reportID,
            type: kIOHIDReportTypeFeature,
            from: device
        )
    }

    private func logInputReport(
        label: String,
        reportID: Int,
        from device: IOHIDDevice
    ) {

        logReport(
            label: label,
            reportID: reportID,
            type: kIOHIDReportTypeInput,
            from: device
        )
    }

    // MARK: - HID Report Descriptor

    private func logReportDescriptor(
        from device: IOHIDDevice,
        deviceID: String
    ) {

        guard !descriptorLoggedDevices.contains(deviceID) else {
            return
        }

        descriptorLoggedDevices.insert(deviceID)

        guard let descriptor = IOHIDDeviceGetProperty(
            device,
            kIOHIDReportDescriptorKey as CFString
        ) as? Data else {
            print("HID REPORT DESCRIPTOR: Not available")
            return
        }

        let bytes = [UInt8](descriptor)

        print("""

        ========================================
        HID REPORT DESCRIPTOR
        ========================================
        Descriptor length: \(bytes.count) bytes
        ========================================

        """)

        for offset in stride(
            from: 0,
            to: bytes.count,
            by: 16
        ) {

            let end = min(offset + 16, bytes.count)
            let chunk = Array(bytes[offset..<end])

            let hex = chunk.map {
                String(format: "%02X", $0)
            }.joined(separator: " ")

            print(
                String(format: "%04X", offset) + ": " + hex
            )
        }

        print("""

        ========================================
        END HID REPORT DESCRIPTOR
        ========================================

        """)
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

        let deviceID = key(for: monitor)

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

            let counterKey = "\(reportType)-\(reportID)"
            let index = fieldCounters[counterKey, default: 0]
            fieldCounters[counterKey] = index + 1

            let cookie = Int(IOHIDElementGetCookie(element))

            let reportSize = Int(IOHIDElementGetReportSize(element))
            let reportCount = Int(IOHIDElementGetReportCount(element))
            let physicalMin = Int(IOHIDElementGetPhysicalMin(element))
            let physicalMax = Int(IOHIDElementGetPhysicalMax(element))
            let elementType = IOHIDElementGetType(element)

            // read() geeft nu de naar de juiste eenheid
            // omgerekende waarde terug voor brightness.
            let value = read(
                element: element,
                from: device
            )

            let control = MonitorControl(
                id: "\(counterKey)-\(cookie)",
                element: element,
                usage: usage,
                reportID: reportID,
                reportType: reportType,
                logicalMin: Int(IOHIDElementGetLogicalMin(element)),
                logicalMax: Int(IOHIDElementGetLogicalMax(element)),
                fieldIndex: index,
                usageIndex: 0,
                value: value
            )

            if usage == 0x10 {

                logReportDescriptor(
                    from: device,
                    deviceID: deviceID
                )

                print("""

                ========================================
                BRIGHTNESS HID DIAGNOSTICS
                ========================================
                Monitor: \(monitor.name)
                Vendor: \(monitor.vendorID)
                Product: \(monitor.productID)
                Location ID: \(monitor.locationID)
                Serial: \(monitor.serialNumber)
                Device key: \(deviceID)
                Usage Page: \(page)
                Usage: \(usage)
                Report ID: \(reportID)
                Report type: \(reportType)
                Element type: \(elementType)
                Logical min: \(control.logicalMin)
                Logical max: \(control.logicalMax)
                Physical min: \(physicalMin)
                Physical max: \(physicalMax)
                Report size: \(reportSize) bits
                Report count: \(reportCount)
                Field index: \(control.fieldIndex)
                Cookie: \(cookie)
                Unit exponent: \(unitExponent(for: element))
                Raw value: \(String(describing: readRaw(element: element, from: device)))
                Decoded value: \(String(describing: control.value))
                ========================================

                """)

                if reportType == kIOHIDReportTypeInput {

                    logInputReport(
                        label: "INPUT REPORT",
                        reportID: reportID,
                        from: device
                    )

                } else if reportType == kIOHIDReportTypeFeature {

                    logFeatureReport(
                        label: "FEATURE REPORT",
                        reportID: reportID,
                        from: device
                    )
                }
            }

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

    // MARK: - Read raw HID value

    private func readRaw(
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

    // MARK: - Read HID value

    func read(
        element: IOHIDElement,
        from device: IOHIDDevice
    ) -> Int? {

        guard let rawValue = readRaw(
            element: element,
            from: device
        ) else {
            return nil
        }

        return decodedValue(
            rawValue,
            for: element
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

        return read(
            element: element,
            from: device
        )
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

        let isBrightness =
            control.usage == 0x10 &&
            control.reportType == kIOHIDReportTypeFeature

        if isBrightness {

            print("""

            ********************************
            BRIGHTNESS WRITE
            ********************************
            Monitor: \(monitor.name)
            Location ID: \(monitor.locationID)
            Serial: \(monitor.serialNumber)
            Requested brightness: \(newValue)
            Logical range: \(control.logicalMin)-\(control.logicalMax)
            Unit exponent: \(unitExponent(for: element))
            ********************************

            """)

            logFeatureReport(
                label: "FEATURE REPORT - BEFORE WRITE",
                reportID: control.reportID,
                from: device
            )
        }

        // The value exposed to the UI is decoded using the HID unit
        // exponent. Convert it back to the raw HID integer before writing.
        // For the LG brightness element with exponent -2:
        // UI value 215 -> HID value 21,500.
//        let isBrightness =
//            control.usage == 0x10 &&
//            control.reportType == kIOHIDReportTypeFeature

        let hidValue: Int

        if isBrightness {
            let exponent = unitExponent(for: element)
            let multiplier = pow(10.0, Double(exponent))
            let encoded = Double(newValue) / multiplier

            guard encoded.isFinite,
                  encoded >= Double(Int.min),
                  encoded <= Double(Int.max) else {
                throw HIDError.invalidHIDValue
            }

            hidValue = Int(encoded.rounded())
        } else {
            hidValue = newValue
        }

        if isBrightness {
            print("""
            BRIGHTNESS ENCODE
            UI value: \(newValue)
            HID value sent: \(hidValue)
            Unit exponent: \(unitExponent(for: element))
            """)
        }

        let value = IOHIDValueCreateWithIntegerValue(
            kCFAllocatorDefault,
            element,
            0,
            CFIndex(hidValue)
        )

        let result = IOHIDDeviceSetValue(
            device,
            element,
            value
        )

        guard result == kIOReturnSuccess else {
            throw HIDError.writeFailed(result)
        }

        if isBrightness {

            logFeatureReport(
                label: "FEATURE REPORT - AFTER WRITE",
                reportID: control.reportID,
                from: device
            )

            logInputReport(
                label: "INPUT REPORT - AFTER WRITE",
                reportID: control.reportID,
                from: device
            )

            if let rawValue = readRaw(
                element: element,
                from: device
            ) {
                let currentValue = decodedValue(
                    rawValue,
                    for: element
                )

                print("""
                BRIGHTNESS READBACK
                Raw value: \(rawValue)
                Decoded value: \(currentValue)
                """)
            }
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
    case invalidHIDValue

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

        case .invalidHIDValue:
            return "The requested HID value could not be encoded safely."
        }
    }
}
