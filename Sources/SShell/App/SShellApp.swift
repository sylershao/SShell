import SwiftUI

@main
struct SShellApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("SShell") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1240, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Quick Connect") {
                    store.showQuickConnect()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Terminal Tab") {
                    store.openTerminalForSelectedServer()
                }
                .keyboardShortcut("t", modifiers: [.command])
            }

            CommandMenu("Workspace") {
                Button(store.isInspectorVisible ? "Hide Inspector" : "Show Inspector") {
                    store.isInspectorVisible.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("Command Palette") {
                    store.showCommandPalette()
                }
                .keyboardShortcut("k", modifiers: [.command])
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 520)
        }
    }
}
