import SwiftUI

@main
struct USBMonitorControlMacApp: App {
    @StateObject private var model = MonitorViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 620)
        }
        .windowStyle(.automatic)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandMenu("Monitor") {
                Button("Refresh devices") { model.refresh() }
                    .keyboardShortcut("r", modifiers: [.command])
                Button("Refresh selected monitor") { model.refreshSelectedValues() }
                    .keyboardShortcut("R", modifiers: [.command, .shift])
                    .disabled(model.selectedMonitor == nil)
            }
        }
    }
}
