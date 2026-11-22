import SwiftUI

struct SettingsView: View {
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var baseURL = ""
    @State private var token = ""

    private var draft: BackendSettings { BackendSettings(baseURL: baseURL, token: token) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("settings.url.placeholder", text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("settings.token.placeholder", text: $token)
                } header: {
                    Text("settings.backend")
                } footer: {
                    Text("settings.footer")
                }
            }
            .navigationTitle("settings.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("action.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("action.save") {
                        store.updateSettings(draft)
                        dismiss()
                    }
                    .disabled(!draft.isComplete)
                }
            }
            .onAppear {
                baseURL = store.settings?.baseURL ?? ""
                token = store.settings?.token ?? ""
            }
        }
    }
}
