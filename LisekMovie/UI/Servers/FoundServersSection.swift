import SwiftUI

/// Servers that announce themselves on the home network; a tap picks one. Searches while
/// it is on the screen.
struct FoundServersSection: View {
    @EnvironmentObject private var app: AppModel
    let pick: (FoundServer) -> Void
    @State private var found: [FoundServer] = []

    var body: some View {
        Section {
            if found.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(L.t("servers_found_none")).font(.footnote).foregroundColor(Theme.textMuted)
                }
            }
            ForEach(found) { server in
                Button { pick(server) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "wifi").foregroundColor(Theme.gold)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: server.name).font(.headline).foregroundColor(Theme.textPrimary)
                            Text(verbatim: Addresses.key(server.address)).font(.caption).foregroundColor(Theme.textMuted)
                        }
                    }
                }
            }
        } header: {
            Text(L.t("servers_found_title"))
        }
        .task { await search() }
    }

    private func search() async {
        let api = app.api
        await withTaskGroup(of: Void.self) { group in
            for await announcement in ServerFinder.announcements() {
                group.addTask {
                    guard let server = await announcement.check({ try await api.hello($0, timeout: 6) }) else { return }
                    await MainActor.run { found = found.with(server) }
                }
            }
        }
    }
}
