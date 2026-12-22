import SwiftUI

/// Films, series and episodes by title (`GET /api/search`).
struct SearchView: View {
    @EnvironmentObject private var app: AppModel
    @State private var query = ""
    @State private var results: SearchResults?
    @State private var searching = false
    @State private var failed = false

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            if let results, !results.isEmpty {
                VStack(alignment: .leading, spacing: 22) {
                    grid("search_movies", results.movies ?? [])
                    grid("search_series", results.series ?? [])
                    if let episodes = results.episodes, !episodes.isEmpty {
                        section("search_episodes") {
                            ForEach(episodes) { hit in
                                Button {
                                    PlayerPresenter.play(app, itemId: hit.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        RemoteImage(path: hit.thumbUrl)
                                            .frame(width: 120, height: 68)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(alignment: .topLeading) { CardMarks(itemId: hit.id) }
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(hit.seriesTitle ?? "").font(.subheadline.weight(.semibold)).foregroundColor(Theme.textPrimary)
                                            Text([episodeLabel(season: hit.season, episode: hit.episode), hit.title].compactMap { $0 }.joined(separator: " · "))
                                                .font(.caption).foregroundColor(Theme.textMuted).lineLimit(2)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            } else if searching {
                ProgressView().tint(Theme.gold).padding(40)
            } else if failed {
                StateView(kind: .failed) { Task { await search() } }
            } else if results != nil {
                Text(L.t("search_none")).foregroundColor(Theme.textMuted).padding(40)
            } else {
                Text(L.t("search_hint")).foregroundColor(Theme.textMuted).padding(40)
            }
        }
        .screen()
        .navigationTitle(L.t("nav_search"))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L.t("search_prompt"))
        .autocorrectionDisabled()
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await search()
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            results = nil
            return
        }
        searching = true
        failed = false
        do {
            let found = try await app.api.search(String(q.prefix(100)))
            guard q == query.trimmingCharacters(in: .whitespaces) else { return }
            results = found
        } catch {
            if !Task.isCancelled { failed = true; results = nil }
        }
        searching = false
    }

    @ViewBuilder
    private func grid(_ titleKey: String, _ items: [MediaItem]) -> some View {
        if !items.isEmpty {
            section(titleKey) {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(items) { item in
                        NavigationLink(value: Route.details(item.id)) { GridPoster(item: item) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ titleKey: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t(titleKey)).font(.title3.weight(.bold)).foregroundColor(Theme.textPrimary)
            content()
        }
    }
}
