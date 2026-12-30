import SafariServices
import SwiftUI

/// Account, language, server switch and sign out.
struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var confirmLogout = false
    @State private var changingPassword = false
    /// The server takes bug reports (`bug_reports` in `/api/client/hello`).
    @State private var reports = false
    /// The server has games on its web page (`/games`).
    @State private var games = false
    @State private var playing: WebPage?
    /// The administrator's panel is open.
    @State private var panel = false
    @AppStorage(PlaybackController.statsKey) private var playerStats = false
    @AppStorage(PlayerPresenter.systemPlayerKey) private var systemPlayer = false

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
                Button(L.t("password_change")) { changingPassword = true }
                if games, let url = app.api.absolute("/games") {
                    Button(L.t("games_open")) { playing = WebPage(url: url) }
                }
            }
            .listRowBackground(Theme.surface)

            if app.user?.isAdmin == true {
                Section {
                    Button { panel = true } label: { Label(L.t("panel_title"), systemImage: "checkmark.shield") }
                } footer: {
                    Text(L.t("panel_footer"))
                }
                .listRowBackground(Theme.surface)
            }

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
                Toggle(L.t("settings_stats"), isOn: $playerStats).tint(Theme.gold)
            } footer: {
                Text(L.t("settings_stats_footer"))
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle(L.t("settings_system_player"), isOn: $systemPlayer).tint(Theme.gold)
            } footer: {
                Text(L.t("settings_system_player_footer"))
            }
            .listRowBackground(Theme.surface)

            Section {
                Button(L.t("switch_server")) { app.switchServer() }
                Button(L.t("log_out"), role: .destructive) { confirmLogout = true }
            }
            .listRowBackground(Theme.surface)

            if reports {
                Section {
                    NavigationLink(L.t("report_title")) { ReportView() }
                } footer: {
                    Text(L.t("report_intro"))
                }
                .listRowBackground(Theme.surface)
            }

            Section {
                row(L.t("app_version"), version)
            } footer: {
                Text(L.t("about_dev_notice")).foregroundColor(Theme.gold)
            }
            .listRowBackground(Theme.surface)
        }
        .navigationDestination(isPresented: $changingPassword) {
            PasswordView {
                changingPassword = false
                app.alert = L.t("password_changed")
            }
        }
        .task(id: app.session?.baseURL) {
            reports = await app.api.has(BugReports.feature)
            // Games are older than `image_variants` and have no feature of their own.
            games = await app.api.has("image_variants")
        }
        .sheet(item: $playing) { SafariPage(url: $0.url).ignoresSafeArea() }
        .fullScreenCover(isPresented: $panel) {
            if let session = app.session { PanelView(api: app.api, session: session) }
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

private struct WebPage: Identifiable {
    let url: URL
    var id: URL { url }
}

/// A web page in the system's browser, over the app.
private struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}
