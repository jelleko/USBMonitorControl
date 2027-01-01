
import Foundation
import SwiftUI
import IOKit.hid

@MainActor
final class MonitorViewModel: ObservableObject {

    @Published var monitors: [MonitorDevice] = []
    @Published var selectedMonitorID: String?
    @Published var controls: [MonitorControl] = []
    @Published var searchText = ""
    @Published var selectedTab = "Controls"
    @Published var status = "Ready to scan for USB monitors"
    @Published var errorMessage: String?
    @Published var isScanning = false
    @Published var log: [String] = []

    // Controls waarvoor een write eerder is mislukt.
    @Published private var failedWriteControlIDs: Set<String> = []

    private let hid = HIDMonitorManager()
    private var monitoringTask: Task<Void, Never>?

    private let monitoringInterval: UInt64 = 2_000_000_000

    // MARK: - Initialization

    init() {
        startMonitoring()
    }

    // MARK: - Computed properties

    var selectedMonitor: MonitorDevice? {
        monitors.first { $0.id == selectedMonitorID }
    }

    var filteredControls: [MonitorControl] {
        guard !searchText.isEmpty else { return controls }

        let vendor = selectedMonitor?.vendorID ?? 0

        return controls.filter {
            MonitorControlNames.name(
                for: $0.usage,
                vendor: vendor
            ).localizedCaseInsensitiveContains(searchText)
            ||
            String(
                format: "0x%02X",
                $0.usage
            ).localizedCaseInsensitiveContains(searchText)
        }
    }

    var featureControls: [MonitorControl] {
        filteredControls.filter {
            $0.reportType == kIOHIDReportTypeFeature
        }
    }

    var inputControls: [MonitorControl] {
        filteredControls.filter {
            $0.reportType == kIOHIDReportTypeInput
        }
    }

    var outputControls: [MonitorControl] {
        filteredControls.filter {
            $0.reportType == kIOHIDReportTypeOutput
        }
    }

    // MARK: - Write failure status

    func hasWriteFailure(for control: MonitorControl) -> Bool {
        failedWriteControlIDs.contains(control.id)
    }

    private func markWriteFailed(_ control: MonitorControl) {
        failedWriteControlIDs.insert(control.id)
    }

    private func clearWriteFailure(_ control: MonitorControl) {
        failedWriteControlIDs.remove(control.id)
    }

    // MARK: - Automatic USB monitoring

    func startMonitoring() {
        guard monitoringTask == nil else { return }

        refresh()

        monitoringTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(
                        nanoseconds: self?.monitoringInterval
                            ?? 2_000_000_000
                    )
                } catch {
                    break
                }

                guard !Task.isCancelled else { break }

                self?.checkForDeviceChanges()
            }
        }
    }

    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
    }

    private func checkForDeviceChanges() {
        guard !isScanning else { return }

        do {
            let found = try hid.discoverMonitors()

            let oldIDs = Set(monitors.map(\.id))
            let newIDs = Set(found.map(\.id))

            guard oldIDs != newIDs else {
                return
            }

            let previousSelection = selectedMonitorID

            monitors = found

            if let previousSelection,
               found.contains(where: { $0.id == previousSelection }) {
                selectedMonitorID = previousSelection
            } else {
                selectedMonitorID = found.first?.id
            }

            if let selectedMonitor {
                loadControls(for: selectedMonitor)

                status = "Connected: \(selectedMonitor.name)"
                appendLog(
                    "USB monitor detected: \(selectedMonitor.name)"
                )
            } else {
                controls = []
                failedWriteControlIDs.removeAll()
                status = "No USB HID monitors found"
                appendLog("USB monitor disconnected")
            }

        } catch {
            errorMessage = error.localizedDescription
            status = "USB monitor detection failed"
            appendLog(
                "ERROR: USB detection — \(error.localizedDescription)"
            )
        }
    }

    // MARK: - Manual refresh

    func refresh() {
        guard !isScanning else { return }

        isScanning = true
        status = "Scanning USB HID devices…"

        Task {
            defer { isScanning = false }

            do {
                let found = try hid.discoverMonitors()

                let previousSelection = selectedMonitorID
                monitors = found

                if let previousSelection,
                   found.contains(where: {
                       $0.id == previousSelection
                   }) {
                    selectedMonitorID = previousSelection
                } else {
                    selectedMonitorID = found.first?.id
                }

                if let selectedMonitor {
                    loadControls(for: selectedMonitor)
                } else {
                    controls = []
                    failedWriteControlIDs.removeAll()
                }

                status = found.isEmpty
                    ? "No USB HID monitors found"
                    : "Found \(found.count) USB HID monitor(s)"

                appendLog(
                    "Discovery completed: \(found.count) monitor(s) found"
                )

            } catch {
                errorMessage = error.localizedDescription
                status = "Device scan failed"

                appendLog(
                    "ERROR: \(error.localizedDescription)"
                )
            }
        }
    }

    // MARK: - Monitor selection

    func selectMonitor(_ id: String?) {
        selectedMonitorID = id

        guard let monitor = selectedMonitor else {
            controls = []
            failedWriteControlIDs.removeAll()
            return
        }

        loadControls(for: monitor)
    }

    // MARK: - Read controls

    func refreshSelectedValues() {
        guard let monitor = selectedMonitor else { return }

        loadControls(for: monitor)
        appendLog("Refreshed controls for \(monitor.name)")
    }

    func read(_ control: MonitorControl) {
        guard let monitor = selectedMonitor else { return }

        guard let index = controls.firstIndex(
            where: { $0.id == control.id }
        ) else {
            return
        }

        let value = hid.read(
            control: control,
            on: monitor
        )

        controls[index].value = value

        appendLog(
            "GET \(control.typeName) usage 0x\(String(control.usage, radix: 16)) → \(value.map(String.init) ?? "unavailable")"
        )

        if value == nil {
            appendLog(
                "WARNING: Could not read the control. The monitor may have disconnected."
            )
        }
    }

    // MARK: - Write controls

    func write(_ value: Int, to control: MonitorControl) {
        guard let monitor = selectedMonitor else { return }

        guard control.canWrite else {
            errorMessage = "This HID control is read-only."
            return
        }

        guard control.hasValidRange else {
            errorMessage = "This control has no valid writable range."
            return
        }

        guard control.isValueInRange(value) else {
            errorMessage = "Value must be between \(control.logicalMin) and \(control.logicalMax)."
            return
        }

        do {
            try hid.write(
                value,
                to: control,
                on: monitor
            )

            // Een succesvolle write wist een eerdere foutmelding.
            clearWriteFailure(control)

            appendLog(
                "SET \(control.typeName) usage 0x\(String(control.usage, radix: 16)) = \(value) succeeded"
            )

            for index in controls.indices
            where controls[index].usage == control.usage
                && controls[index].reportID == control.reportID {
                controls[index].value = value
            }

        } catch {
            // Alleen deze control krijgt een zichtbare foutstatus.
            markWriteFailed(control)

            errorMessage = error.localizedDescription

            appendLog(
                "ERROR: SET failed — \(error.localizedDescription)"
            )
        }
    }

    // MARK: - Load controls

    private func loadControls(for monitor: MonitorDevice) {
        controls = hid.controls(for: monitor)

        appendLog(
            "Loaded \(controls.count) HID elements from \(monitor.name)"
        )
    }

    // MARK: - Logging

    func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"

        log.insert(
            "[\(formatter.string(from: Date()))] \(message)",
            at: 0
        )

        if log.count > 300 {
            log.removeLast(log.count - 300)
        }
    }
}
