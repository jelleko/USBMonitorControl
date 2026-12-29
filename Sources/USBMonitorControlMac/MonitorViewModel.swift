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

    private let hid = HIDMonitorManager()

    var selectedMonitor: MonitorDevice? { monitors.first { $0.id == selectedMonitorID } }
    var filteredControls: [MonitorControl] {
        guard !searchText.isEmpty else { return controls }
        let vendor = selectedMonitor?.vendorID ?? 0
        return controls.filter { MonitorControlNames.name(for: $0.usage, vendor: vendor).localizedCaseInsensitiveContains(searchText) || String(format: "0x%02X", $0.usage).localizedCaseInsensitiveContains(searchText) }
    }
    var featureControls: [MonitorControl] { filteredControls.filter { $0.reportType == kIOHIDReportTypeFeature } }
    var inputControls: [MonitorControl] { filteredControls.filter { $0.reportType == kIOHIDReportTypeInput } }
    var outputControls: [MonitorControl] { filteredControls.filter { $0.reportType == kIOHIDReportTypeOutput } }

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        status = "Scanning USB HID devices…"
        Task {
            defer { isScanning = false }
            do {
                let found = try hid.discoverMonitors()
                monitors = found
                if let selectedMonitorID, found.contains(where: { $0.id == selectedMonitorID }) {
                    self.selectedMonitorID = selectedMonitorID
                } else {
                    self.selectedMonitorID = found.first?.id
                }
                if let selectedMonitor { loadControls(for: selectedMonitor) }
                else { controls = []; status = "No USB HID monitors found" }
                status = found.isEmpty ? "No USB HID monitors found" : "Found \(found.count) USB HID monitor(s)"
                appendLog("Discovery completed: \(found.count) monitor(s) found")
            } catch {
                errorMessage = error.localizedDescription
                status = "Device scan failed"
                appendLog("ERROR: \(error.localizedDescription)")
            }
        }
    }

    func selectMonitor(_ id: String?) {
        selectedMonitorID = id
        guard let monitor = selectedMonitor else { controls = []; return }
        loadControls(for: monitor)
    }

    func refreshSelectedValues() {
        guard let monitor = selectedMonitor else { return }
        loadControls(for: monitor)
        appendLog("Refreshed controls for \(monitor.name)")
    }

    func write(_ value: Int, to control: MonitorControl) {
        guard let monitor = selectedMonitor else { return }
        do {
            try hid.write(value, to: control, on: monitor)
            appendLog("SET \(control.typeName) usage 0x\(String(control.usage, radix: 16)) = \(value) succeeded")
            loadControls(for: monitor)
        } catch {
            errorMessage = error.localizedDescription
            appendLog("ERROR: SET failed — \(error.localizedDescription)")
        }
    }

    func read(_ control: MonitorControl) {
        guard let monitor = selectedMonitor else { return }
        guard let index = controls.firstIndex(where: { $0.id == control.id }) else { return }
        let value = hid.read(element: control.element, from: monitor.device)
        controls[index].value = value
        appendLog("GET \(control.typeName) usage 0x\(String(control.usage, radix: 16)) → \(value.map(String.init) ?? "unavailable")")
    }

    private func loadControls(for monitor: MonitorDevice) {
        controls = hid.controls(for: monitor).map { control in
            var copy = control
            copy.value = hid.read(element: control.element, from: monitor.device)
            return copy
        }
        appendLog("Loaded \(controls.count) HID elements from \(monitor.name)")
    }

    func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        log.insert("[\(formatter.string(from: Date()))] \(message)", at: 0)
        if log.count > 300 { log.removeLast(log.count - 300) }
    }
}
