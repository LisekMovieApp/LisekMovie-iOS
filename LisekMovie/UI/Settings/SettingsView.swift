import SwiftUI

/// Account, language, server switch and sign out.
struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var confirmLogout = false

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        List {
            Section(L.t("settings_account")) {
                row(L.t("field_username"), app.user?.username ?? app.session?.username ?? "")
                row(L.t("field_server"), app.session?.server.url ?? "")
                if let v = app.session?.server.version { row(L.t("server_version"), v) }
            }
            .listRowBackground(Theme.surface)

            Section(L.t("settings_language")) {
                Picker(L.t("settings_language"), selection: Binding(get: { app.language }, set: { app.chooseLanguage($0) })) {
                    Text("Polski").tag("pl")
                    Text("English").tag("en")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .listRowBackground(Theme.surface)

            Section {
                Button(L.t("switch_server")) { app.switchServer() }
                Button(L.t("log_out"), role: .destructive) { confirmLogout = true }
            }
            .listRowBackground(Theme.surface)

            Section {
                row(L.t("app_version"), version)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .screen()
        .navigationTitle(L.t("nav_settings"))
        .confirmationDialog(L.t("log_out_confirm"), isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(L.t("log_out"), role: .destructive) { Task { await app.logout() } }
            Button(L.t("cancel"), role: .cancel) {}
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundColor(Theme.textMuted)
            Spacer()
            Text(value).foregroundColor(Theme.textPrimary).lineLimit(1).truncationMode(.middle)
        }
    }
}
