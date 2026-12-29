import SwiftUI
import IOKit.hid

struct ContentView: View {
    @EnvironmentObject private var model: MonitorViewModel
    @State private var selectedSection = "Controls"

    private let sections = ["Controls", "HID Inspector", "Activity Log", "About"]

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                topBar
                Divider()
                Group {
                    switch selectedSection {
                    case "Controls": controlsView
                    case "HID Inspector": inspectorView
                    case "Activity Log": logView
                    default: aboutView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .alert("USB Monitor Control", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "Unknown error") }
        .onAppear { model.refresh() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "display.2")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("USB Monitor Control").font(.headline)
                    Text("macOS edition").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.top, 12)

            HStack {
                Text("MONITORS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Scan USB devices")
            }.padding(.horizontal, 12)

            if model.monitors.isEmpty {
                if #available(macOS 14.0, *) {
                    ContentUnavailableView("No monitors found", systemImage: "display", description: Text("Connect a USB HID monitor and scan again."))
                        .padding(.horizontal, 6)
                } else {
                    // Fallback on earlier versions
                }
            } else {
                List(selection: Binding(get: { model.selectedMonitorID }, set: { model.selectMonitor($0) })) {
                    ForEach(model.monitors) { monitor in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(monitor.name).font(.body.weight(.medium))
                            Text(monitor.usbID).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        .tag(Optional(monitor.id))
                    }
                }
                .listStyle(.sidebar)
            }
            Spacer(minLength: 4)
            Divider()
            ForEach(sections, id: \.self) { section in
                Button { selectedSection = section } label: {
                    Label(section, systemImage: icon(for: section))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selectedSection == section ? Color.accentColor : Color.primary)
                .padding(.horizontal, 12).padding(.vertical, 5)
            }
            .padding(.bottom, 10)
        }
        .frame(minWidth: 225)
        .background(Color(nsColor: .underPageBackgroundColor))
        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 300)
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedSection).font(.title2.weight(.semibold))
                if let monitor = model.selectedMonitor {
                    Text("\(monitor.name)  ·  USB \(monitor.usbID)  ·  Firmware \(monitor.versionText)")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(model.status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isScanning { ProgressView().controlSize(.small) }
            Button("Refresh") { model.refreshSelectedValues() }
                .disabled(model.selectedMonitor == nil)
        }
        .padding(.horizontal, 22).padding(.vertical, 15)
    }

    private var controlsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.selectedMonitor == nil {
                    if #available(macOS 14.0, *) {
                        ContentUnavailableView("Select a monitor", systemImage: "display", description: Text("Connect a supported USB monitor to get started."))
                            .frame(maxWidth: .infinity, minHeight: 350)
                    } else {
                        // Fallback on earlier versions
                    }
                } else {
                    HStack {
                        Label("\(model.controls.count) controls detected", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        TextField("Search controls", text: $model.searchText)
                            .textFieldStyle(.roundedBorder).frame(width: 210)
                    }
                    controlGroup(title: "FEATURE CONTROLS", controls: model.featureControls)
                    controlGroup(title: "OUTPUT CONTROLS", controls: model.outputControls)
                    controlGroup(title: "INPUT CONTROLS", controls: model.inputControls)
                }
            }
            .padding(22)
        }
    }

    private func controlGroup(title: String, controls: [MonitorControl]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(controls.count)").font(.caption2.monospaced()).foregroundStyle(.tertiary)
            }
            if controls.isEmpty {
                Text("No controls available").font(.caption).foregroundStyle(.tertiary).padding(.vertical, 5)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(controls) { control in
                        ControlRow(control: control, vendorID: model.selectedMonitor?.vendorID ?? 0, onRead: { model.read(control) }) { value in model.write(value, to: control) }
                        if control.id != controls.last?.id { Divider().padding(.leading, 14) }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
            }
        }
    }

    private var inspectorView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Raw HID element inventory").font(.headline)
                Spacer()
                Text("USB Monitor Class · VESA page 0x82").font(.caption).foregroundStyle(.secondary)
            }
            Table(model.filteredControls) {
                TableColumn("Name") { c in Text(MonitorControlNames.name(for: c.usage, vendor: model.selectedMonitor?.vendorID ?? 0)) }
                TableColumn("Type") { c in Text(c.typeName).font(.caption.monospaced()) }
                TableColumn("Usage") { c in Text(String(format: "0x%02X", c.usage)).font(.caption.monospaced()) }
                TableColumn("Report ID") { c in Text(String(format: "0x%02X", c.reportID)).font(.caption.monospaced()) }
                TableColumn("Logical range") { c in Text("\(c.logicalMin)…\(c.logicalMax)").font(.caption.monospaced()) }
                TableColumn("Value") { c in Text(c.value.map(String.init) ?? "—").font(.caption.monospaced()) }
            }
            .overlay {
                if model.selectedMonitor == nil { if #available(macOS 14.0, *) {
                    ContentUnavailableView("No monitor selected", systemImage: "display")
                } else {
                    // Fallback on earlier versions
                } }
            }
        }
        .padding(22)
    }

    private var logView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Diagnostic activity").font(.headline)
                Spacer()
                Button("Clear log") { model.log.removeAll() }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(22)
    }

    private var aboutView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "display.2").font(.system(size: 42)).foregroundStyle(.tint)
                Text("USB Monitor Control for macOS").font(.title.bold())
                Text("A native SwiftUI port inspired by usbmonctl by Ondrej Zary.")
                Text("The application discovers USB HID Monitor Class devices, enumerates INPUT, OUTPUT and FEATURE elements, reads element values, and writes writable controls through Apple's IOKit HID API.")
                Divider()
                Text("Compatibility notes").font(.headline)
                Text("Not every monitor exposes its controls through USB HID. DDC/CI over DisplayPort or HDMI is a separate transport and is not implemented by usbmonctl. Some HID controls may be read-only or rejected by the monitor.")
                Text("Original project: github.com/ondrej-zary/usbmonctl · Original version 1.4 · GPL-3.0")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 650, alignment: .leading)
            .padding(30)
        }
    }

    private func icon(for section: String) -> String {
        switch section {
        case "Controls": return "slider.horizontal.3"
        case "HID Inspector": return "list.bullet.rectangle"
        case "Activity Log": return "text.alignleft"
        default: return "info.circle"
        }
    }
}

private struct ControlRow: View {
    let control: MonitorControl
    let vendorID: Int
    let onRead: () -> Void
    let onWrite: (Int) -> Void
    @State private var editValue = ""

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(MonitorControlNames.name(for: control.usage, vendor: vendorID)).font(.body.weight(.medium))
                Text("Usage 0x\(String(control.usage, radix: 16, uppercase: true)) · Report 0x\(String(control.reportID, radix: 16, uppercase: true)) · \(control.logicalMin)…\(control.logicalMax)")
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            if control.canWrite && control.logicalMax > control.logicalMin && control.logicalMax - control.logicalMin <= 1000 {
                Text(control.value.map(String.init) ?? "—").font(.system(.body, design: .monospaced)).frame(minWidth: 38, alignment: .trailing)
                Button("Read", action: onRead)
                    .controlSize(.small).disabled(!control.canRead)
                TextField("Value", text: $editValue)
                    .textFieldStyle(.roundedBorder).frame(width: 75)
                Button("Set") {
                    if let value = Int(editValue) { onWrite(value) }
                }
                .controlSize(.small).disabled(Int(editValue) == nil)
            } else {
                Text(control.value.map(String.init) ?? "Unavailable")
                    .font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                if control.canRead {
                    Button("Read", action: onRead)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .onAppear { editValue = control.value.map(String.init) ?? "" }
    }
}
