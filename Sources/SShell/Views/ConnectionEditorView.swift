import SwiftUI

struct ConnectionEditorView: View {
    let mode: ConnectionEditorMode
    let onSave: (ConnectionDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ConnectionDraft

    init(mode: ConnectionEditorMode, draft: ConnectionDraft, onSave: @escaping (ConnectionDraft) -> Void) {
        self.mode = mode
        self.onSave = onSave
        _draft = State(initialValue: draft)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Connection") {
                    TextField("Name", text: $draft.name)
                    TextField("Host", text: $draft.host)
                    TextField("Port", text: $draft.portText)
                    TextField("Username", text: $draft.username)
                }

                Section("Organization") {
                    TextField("Group", text: $draft.group)
                    TextField("Tags", text: $draft.tagsText)
                        .help("Separate tags with commas")
                }

                Section("Authentication") {
                    Picker("Method", selection: $draft.authMethod) {
                        ForEach(AuthMethod.allCases) { method in
                            Text(method.rawValue)
                                .tag(method)
                        }
                    }

                    if draft.authMethod == .password {
                        SecureField("Password", text: $draft.password)
                        Text(passwordHelpText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .padding(20)

            Divider()

            HStack {
                Text(validationMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                Button("Save") {
                    onSave(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.isValid)
            }
            .padding(16)
        }
        .frame(width: 460)
        .navigationTitle(mode.title)
    }

    private var validationMessage: String {
        if draft.isValid {
            return "Connection settings are ready to save."
        }
        if draft.authMethod == .password && !draft.passwordRequirementSatisfied {
            return "Password is required for password authentication."
        }
        return "Name, host, username, and a valid port are required."
    }

    private var passwordHelpText: String {
        if draft.hasStoredPassword {
            return "Leave blank to keep the saved Keychain password."
        }
        return "Saved securely in macOS Keychain."
    }
}
