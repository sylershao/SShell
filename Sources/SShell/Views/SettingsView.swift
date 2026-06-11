import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Form {
            Section("Appearance") {
                Toggle("Reduce glass intensity", isOn: $store.reducedGlass)
                Stepper(value: $store.terminalFontSize, in: 11...18, step: 1) {
                    Text("Terminal font size: \(Int(store.terminalFontSize))")
                }
            }

            Section("Security") {
                Toggle("Prefer SSH agent", isOn: .constant(true))
                Toggle("Confirm before saving passwords", isOn: .constant(true))
            }

            Section("SSH Defaults") {
                TextField("Default username", text: .constant("deploy"))
                TextField("Default port", text: .constant("22"))
            }
        }
        .padding(20)
    }
}

