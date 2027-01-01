
import SwiftUI
import IOKit.hid

struct ContentView: View {

    @EnvironmentObject private var model: MonitorViewModel
    @State private var selectedSection = "Controls"

    private let sections = [
        "Controls",
        "HID Inspector",
        "Activity Log",
        "About"
    ]

    var body: some View {

        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                topBar
                Divider()

                Group {
                    switch selectedSection {
                    case "Controls":
                        controlsView
                    case "HID Inspector":
                        inspectorView
                    case "Activity Log":
                        logView
                    default:
                        aboutView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .alert(
            "USB Monitor Control",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: {
                    if !$0 {
                        model.errorMessage = nil
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                model.errorMessage = nil
            }
        } message: {
            Text(model.errorMessage ?? "Unknown error")
        }
        .onAppear {
            model.refresh()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {

        VStack(alignment: .leading, spacing: 14) {

            HStack(spacing: 9) {

                Image(systemName: "display.2")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.tint)

                VStack(alignment: .leading, spacing: 1) {
                    Text("USB Monitor Control")
                        .font(.headline)

                    Text("macOS edition")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            HStack {

                Text("MONITORS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    model.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Scan USB devices")
            }
            .padding(.horizontal, 12)

            if model.monitors.isEmpty {

                VStack(alignment: .leading, spacing: 8) {

                    Image(systemName: "display")
                        .font(.title2)
                        .foregroundStyle(.secondary)

                    Text("No monitors found")
                        .font(.headline)

                    Text("Connect a USB HID monitor and scan again.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)

            } else {

                List(
                    selection: Binding(
                        get: { model.selectedMonitorID },
                        set: { model.selectMonitor($0) }
                    )
                ) {

                    ForEach(model.monitors) { monitor in

                        VStack(alignment: .leading, spacing: 3) {

                            Text(monitor.name)
                                .font(.body.weight(.medium))

                            Text(monitor.usbID)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .tag(Optional(monitor.id))
                    }
                }
                .listStyle(.sidebar)
            }

            Spacer(minLength: 4)

            Divider()

            ForEach(sections, id: \.self) { section in

                Button {
                    selectedSection = section
                } label: {

                    Label(
                        section,
                        systemImage: icon(for: section)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(
                    selectedSection == section
                    ? Color.accentColor
                    : Color.primary
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            }
            .padding(.bottom, 10)
        }
        .frame(minWidth: 225)
        .background(Color(nsColor: .underPageBackgroundColor))
        .navigationSplitViewColumnWidth(
            min: 220,
            ideal: 250,
            max: 300
        )
    }

    // MARK: - Top bar

    private var topBar: some View {

        HStack {

            VStack(alignment: .leading, spacing: 2) {

                Text(selectedSection)
                    .font(.title2.weight(.semibold))

                if let monitor = model.selectedMonitor {

                    Text(
                        "\(monitor.name) · USB \(monitor.usbID) · Firmware \(monitor.versionText)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                } else {

                    Text(model.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if model.isScanning {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Refresh") {
                model.refreshSelectedValues()
            }
            .disabled(model.selectedMonitor == nil)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
    }

    // MARK: - Controls

    private var controlsView: some View {

        ScrollView {

            VStack(alignment: .leading, spacing: 20) {

                if model.selectedMonitor == nil {

                    VStack(spacing: 12) {

                        Image(systemName: "display")
                            .font(.system(size: 42))
                            .foregroundStyle(.secondary)

                        Text("Select a monitor")
                            .font(.title2.weight(.semibold))

                        Text("Connect a supported USB monitor to get started.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 350)

                } else {

                    HStack {

                        Label(
                            "\(model.controls.count) controls detected",
                            systemImage: "slider.horizontal.3"
                        )
                        .font(.subheadline.weight(.medium))

                        Spacer()

                        TextField(
                            "Search controls",
                            text: $model.searchText
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                    }

                    controlGroup(
                        title: "FEATURE CONTROLS",
                        controls: model.featureControls
                    )

                    controlGroup(
                        title: "OUTPUT CONTROLS",
                        controls: model.outputControls
                    )

                    controlGroup(
                        title: "INPUT CONTROLS",
                        controls: model.inputControls
                    )
                }
            }
            .padding(22)
        }
    }

    private func controlGroup(
        title: String,
        controls: [MonitorControl]
    ) -> some View {

        VStack(alignment: .leading, spacing: 10) {

            HStack {

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("\(controls.count)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }

            if controls.isEmpty {

                Text("No controls available")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 5)

            } else {

                LazyVStack(spacing: 0) {

                    ForEach(controls) { control in

                        ControlRow(
                            control: control,
                            vendorID: model.selectedMonitor?.vendorID ?? 0,
                            writeFailed: model.hasWriteFailure(for: control),
                            onRead: {
                                model.read(control)
                            },
                            onWrite: { value in
                                model.write(value, to: control)
                            }
                        )

                        if control.id != controls.last?.id {
                            Divider()
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.primary.opacity(0.08))
                )
            }
        }
    }

    // MARK: - HID Inspector

    private var inspectorView: some View {

        VStack(alignment: .leading, spacing: 12) {

            HStack {

                Text("Raw HID element inventory")
                    .font(.headline)

                Spacer()

                Text("USB Monitor Class · VESA page 0x82")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if model.selectedMonitor == nil {

                VStack(spacing: 12) {

                    Image(systemName: "display")
                        .font(.system(size: 42))
                        .foregroundStyle(.secondary)

                    Text("No monitor selected")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            } else {

                Table(model.filteredControls) {

                    TableColumn("Name") { c in
                        Text(
                            MonitorControlNames.name(
                                for: c.usage,
                                vendor: model.selectedMonitor?.vendorID ?? 0
                            )
                        )
                    }

                    TableColumn("Type") { c in
                        Text(c.typeName)
                            .font(.caption.monospaced())
                    }

                    TableColumn("Usage") { c in
                        Text(String(format: "0x%02X", c.usage))
                            .font(.caption.monospaced())
                    }

                    TableColumn("Report ID") { c in
                        Text(String(format: "0x%02X", c.reportID))
                            .font(.caption.monospaced())
                    }

                    TableColumn("Logical range") { c in
                        Text("\(c.logicalMin)…\(c.logicalMax)")
                            .font(.caption.monospaced())
                    }

                    TableColumn("Value") { c in
                        Text(c.value.map(String.init) ?? "—")
                            .font(.caption.monospaced())
                    }
                }
            }
        }
        .padding(22)
    }

    // MARK: - Activity Log

    private var logView: some View {

        VStack(alignment: .leading, spacing: 10) {

            HStack {

                Text("Diagnostic activity")
                    .font(.headline)

                Spacer()

                Button("Clear log") {
                    model.log.removeAll()
                }
            }

            ScrollView {

                LazyVStack(alignment: .leading, spacing: 6) {

                    ForEach(
                        Array(model.log.enumerated()),
                        id: \.offset
                    ) { _, line in

                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .frame(
                                maxWidth: .infinity,
                                alignment: .leading
                            )
                    }
                }
                .padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(22)
    }

    // MARK: - About

    private var aboutView: some View {

        ScrollView {

            VStack(alignment: .leading, spacing: 14) {

                Image(systemName: "display.2")
                    .font(.system(size: 42))
                    .foregroundStyle(.tint)

                Text("USB Monitor Control for macOS")
                    .font(.title.bold())

                Text(
                    "A native SwiftUI port inspired by usbmonctl by Ondrej Zary."
                )

                Text(
                    "The application discovers USB HID Monitor Class devices, enumerates INPUT, OUTPUT and FEATURE elements, reads element values, and writes writable controls through Apple's IOKit HID API."
                )

                Divider()

                Text("Compatibility notes")
                    .font(.headline)

                Text(
                    "Not every monitor exposes its controls through USB HID. DDC/CI over DisplayPort or HDMI is a separate transport and is not implemented. Some HID controls may be read-only or rejected by the monitor."
                )

                Text(
                    "Original project: github.com/ondrej-zary/usbmonctl · Original version 1.4 · GPL-3.0"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 650, alignment: .leading)
            .padding(30)
        }
    }

    // MARK: - Icons

    private func icon(for section: String) -> String {

        switch section {

        case "Controls":
            return "slider.horizontal.3"

        case "HID Inspector":
            return "list.bullet.rectangle"

        case "Activity Log":
            return "text.alignleft"

        default:
            return "info.circle"
        }
    }
}

// MARK: - Control Row

private struct ControlRow: View {

    let control: MonitorControl
    let vendorID: Int
    let writeFailed: Bool
    let onRead: () -> Void
    let onWrite: (Int) -> Void

    @State private var editValue = ""
    @State private var sliderValue: Double = 0

    @FocusState private var valueFieldFocused: Bool

    private var controlName: String {
        MonitorControlNames.name(
            for: control.usage,
            vendor: vendorID
        )
    }

    private var parsedValue: Int? {
        Int(editValue)
    }

    private var valueIsValid: Bool {
        guard let value = parsedValue else {
            return false
        }

        return control.isValueInRange(value)
    }

    private var validationMessage: String? {
        guard !editValue.isEmpty else {
            return nil
        }

        guard let value = parsedValue else {
            return "Enter a whole number."
        }

        if value < control.logicalMin {
            return "Minimum value is \(control.logicalMin)."
        }

        if value > control.logicalMax {
            return "Maximum value is \(control.logicalMax)."
        }

        return nil
    }

    private var isBrightness: Bool {
        control.usage == 0x10 &&
        control.canEdit
    }

    var body: some View {
        Group {
            if isBrightness {
                brightnessControl
            } else {
                standardControl
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .onAppear {
            syncValues()
        }
        .onChange(of: control.value) { newValue in
            if let newValue {
                editValue = String(newValue)
                sliderValue = Double(newValue)
            }
        }
    }

    // MARK: - Brightness

    
    private var brightnessControl: some View {
        VStack(alignment: .leading, spacing: 12) {

            HStack {
                Label(controlName, systemImage: "sun.max.fill")
                    .font(.body.weight(.medium))

                Spacer()

                Text(
                    "\(Int(sliderValue.rounded())) / \(control.logicalMax)"
                )
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
            }

            Slider(
                value: $sliderValue,
                in: Double(control.logicalMin)...Double(control.logicalMax),
                onEditingChanged: { isEditing in
                    if !isEditing {
                        onWrite(Int(sliderValue.rounded()))
                    }
                }
            )

            HStack {
                Text("\(control.logicalMin)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Read", action: onRead)
                    .controlSize(.small)
                    .disabled(!control.canRead)

                Text("\(control.logicalMax)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            if writeFailed {
                writeFailureLabel
            }

            technicalDetails
        }
    }


    // MARK: - Standard controls

    private var standardControl: some View {
        VStack(alignment: .leading, spacing: 7) {

            HStack(spacing: 14) {

                VStack(alignment: .leading, spacing: 3) {
                    Text(controlName)
                        .font(.body.weight(.medium))

                    Text(
                        "Usage 0x\(String(control.usage, radix: 16, uppercase: true)) · Report 0x\(String(control.reportID, radix: 16, uppercase: true)) · \(control.logicalMin)…\(control.logicalMax)"
                    )
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Text(control.value.map(String.init) ?? "—")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)

                if control.canRead {
                    Button("Read", action: onRead)
                        .controlSize(.small)
                }

                if control.canEdit {

                    TextField("Value", text: $editValue)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 85)
                        .focused($valueFieldFocused)
                        .onSubmit {
                            applyTextValue()
                        }

                    Button("Set") {
                        applyTextValue()
                    }
                    .controlSize(.small)
                    .disabled(!valueIsValid)
                }
            }

            if writeFailed {
                writeFailureLabel
            } else if !control.canWrite {
                Label(
                    "Read only — this report type does not support writing.",
                    systemImage: "lock"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let validationMessage {
                Label(
                    validationMessage,
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Status

    private var writeFailureLabel: some View {
        Label(
            "Write failed — monitor may not support this control.",
            systemImage: "exclamationmark.triangle.fill"
        )
        .font(.caption)
        .foregroundStyle(.orange)
    }

    private var technicalDetails: some View {
        Text(
            "Usage 0x\(String(control.usage, radix: 16, uppercase: true)) · Report 0x\(String(control.reportID, radix: 16, uppercase: true)) · \(control.typeName)"
        )
        .font(.caption2.monospaced())
        .foregroundStyle(.tertiary)
    }

    // MARK: - Actions

    private func applyTextValue() {
        guard let value = parsedValue,
              control.isValueInRange(value),
              control.canEdit else {
            return
        }

        valueFieldFocused = false
        onWrite(value)
    }

    private func syncValues() {
        if let value = control.value {
            editValue = String(value)
            sliderValue = Double(value)
        } else {
            editValue = ""
            sliderValue = Double(control.logicalMin)
        }
    }
}
