import AppKit
import SwiftUI

@main
struct SShellApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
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
                    store.openConnectedTerminalForSelectedServer()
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

                Divider()

                Button("Manage Workspaces") {
                    store.prepareWorkspaceSettings()
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
            }

            CommandGroup(after: .windowArrangement) {
                Divider()

                Button("Save Workspace Layout") {
                    store.saveCurrentLayout()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Menu("Saved Workspace Layouts") {
                    if store.savedLayouts.isEmpty {
                        Text("No Saved Layouts")
                    } else {
                        ForEach(store.savedLayouts) { layout in
                            Button(layout.name) {
                                store.restoreLayout(layout.id)
                            }
                        }
                    }
                }
            }

            CommandGroup(replacing: .help) {
                Button("SShell Debug Console") {
                    openWindow(id: "debug-console")
                }
                .keyboardShortcut("0", modifiers: [.command, .shift])
            }
        }

        Window("Debug Console", id: "debug-console") {
            DebugConsoleView()
                .environmentObject(store)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 900, height: 620)

        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 520)
        }
    }
}
