import SwiftUI

/// Saved servers; the first screen when signed out.
struct ServersView: View {
    @EnvironmentObject private var app: AppModel
    @State private var adding = false
    @State private var loginTo: ServerEntry?
    @State private var deleting: ServerEntry?

    var body: some View {
        Group {
            if app.servers.isEmpty {
                empty
            } else {
                list
            }
        }
        .screen()
        .navigationTitle(L.t("servers_title"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel(L.t("add_server"))
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                EditServerView { entry in
                    adding = false
                    loginTo = entry
                }
            }
            .environmentObject(app)
        }
        .navigationDestination(isPresented: Binding(get: { loginTo != nil }, set: { if !$0 { loginTo = nil } })) {
            if let server = loginTo { LoginView(server: server) }
        }
        .confirmationDialog(
            L.f("delete_server_title", deleting?.name ?? ""),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button(L.t("delete"), role: .destructive) {
                if let d = deleting { app.deleteServer(d) }
                deleting = nil
            }
            Button(L.t("cancel"), role: .cancel) { deleting = nil }
        } message: {
            Text(L.t("delete_server_body"))
        }
    }

    private var empty: some View {
        VStack(spacing: 24) {
            Logo(height: 64)
            Text(L.t("servers_empty"))
                .multilineTextAlignment(.center)
                .foregroundColor(Theme.textBody)
            Button(L.t("add_server")) { adding = true }
                .buttonStyle(GoldButtonStyle())
                .frame(maxWidth: 280)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            ForEach(app.sortedServers) { server in
                Button {
                    if !app.open(server) { loginTo = server }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "server.rack")
                            .font(.title3)
                            .foregroundColor(Theme.gold)
                            .frame(width: 32)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(server.name).font(.headline).foregroundColor(Theme.textPrimary)
                            Text(server.url).font(.caption).foregroundColor(Theme.textMuted)
                            if let user = server.username, app.hasToken(server) {
                                Text(L.f("signed_in_as", user)).font(.caption).foregroundColor(Theme.success)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(Theme.textSubtle)
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(Theme.surface)
                .swipeActions {
                    Button(L.t("delete")) { deleting = server }.tint(Theme.error)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

/// Address and name of a new server; checks that a LisekMovie server answers.
struct EditServerView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let onSaved: (ServerEntry) -> Void

    @State private var address = ""
    @State private var name = ""
    @State private var checking = false
    @State private var error: String?

    private var isCleartext: Bool {
        guard let url = Addresses.normalize(address) else { return false }
        return url.scheme == "http" && Addresses.cleartextAllowed(url)
    }

    var body: some View {
        Form {
            FoundServersSection { server in
                address = Addresses.key(server.address)
                if name.isEmpty { name = server.name }
                save()
            }
            .disabled(checking)
            .listRowBackground(Theme.surface)

            Section {
                TextField(L.t("field_server"), text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(L.t("field_server_name"), text: $name)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L.t("server_address_help"))
                    if isCleartext {
                        Text(L.t("cleartext_warning")).foregroundColor(Theme.gold)
                    }
                    if let error {
                        Text(error).foregroundColor(Theme.error)
                    }
                }
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .screen()
        .navigationTitle(L.t("add_server"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L.t("cancel")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if checking {
                    ProgressView()
                } else {
                    Button(L.t("save_server"), action: save)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        checking = true
        error = nil
        Task {
            do {
                let entry = try await app.addServer(address: address, name: name)
                checking = false
                onSaved(entry)
            } catch let e as UserMessage {
                error = e.text
                checking = false
            } catch {
                self.error = L.t("error_generic")
                checking = false
            }
        }
    }
}
