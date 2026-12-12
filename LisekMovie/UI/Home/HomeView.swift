import SwiftUI

/// Start page of the web panel: hero, continue watching and the server's rows.
struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    @State private var feed: HomeFeed?
    @State private var continueWatching: [WatchState] = []
    @State private var failed = false

    var body: some View {
        Group {
            if let feed {
                content(feed)
            } else if failed {
                StateView(kind: .failed) { Task { await load() } }
            } else {
                StateView(kind: .loading)
            }
        }
        .screen()
        .toolbar {
            ToolbarItem(placement: .principal) { Logo(height: 26) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { if feed == nil { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .lisekPlaybackEnded)) { _ in
            Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                await load()
            }
        }
    }

    private func load() async {
        failed = false
        async let home = app.api.home()
        async let list = app.api.watchList()
        do {
            let loaded = try await home
            continueWatching = ((try? await list) ?? []).filter(\.inProgress)
            feed = loaded
        } catch {
            if feed == nil { failed = true }
        }
    }

    private func content(_ feed: HomeFeed) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if let hero = feed.hero {
                    HeroView(item: hero)
                }
                if !continueWatching.isEmpty {
                    MediaRow(title: L.t("row_continue")) {
                        ForEach(continueWatching) { entry in
                            Button {
                                PlayerPresenter.play(app, itemId: entry.id)
                            } label: {
                                LandscapeCard(
                                    imagePath: "/api/media/\(entry.id)/backdrop",
                                    title: entry.title ?? "",
                                    caption: caption(entry),
                                    progress: entry.progress
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                row("row_top10", feed.top10)
                row("row_recently_added", feed.recentlyAdded)
                row("row_recommended", feed.recommended)
                row("row_popular", feed.popular)
            }
            .padding(.bottom, 24)
        }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func row(_ titleKey: String, _ items: [MediaItem]?) -> some View {
        if let items, !items.isEmpty {
            MediaRow(title: L.t(titleKey)) {
                ForEach(items) { item in
                    NavigationLink(value: Route.details(item.id)) {
                        PosterCard(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func caption(_ entry: WatchState) -> String {
        let minutes = L.f("minutes_left", entry.minutesLeft)
        if let ep = episodeLabel(season: entry.season, episode: entry.episode) { return ep + " · " + minutes }
        return minutes
    }
}

/// Big backdrop with the title, overview and Play / More info.
struct HeroView: View {
    @EnvironmentObject private var app: AppModel
    let item: MediaItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(path: item.backdropUrl ?? item.posterUrl)
                .frame(height: 300)
                .frame(maxWidth: .infinity)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.6), .black], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(item.displayTitle)
                    .font(.largeTitle.weight(.heavy))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(2)
                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.subheadline)
                        .foregroundColor(Theme.textBody)
                        .lineLimit(3)
                }
                HStack(spacing: 10) {
                    // A series opens its page, where the right episode is picked.
                    if !item.isSeries {
                        Button {
                            PlayerPresenter.play(app, itemId: item.id)
                        } label: {
                            Label(L.t("play"), systemImage: "play.fill")
                        }
                        .buttonStyle(GoldButtonStyle())
                        .frame(maxWidth: 160)
                    }
                    NavigationLink(value: Route.details(item.id)) {
                        Label(L.t("more_info"), systemImage: "info.circle")
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
            .padding(16)
        }
        .frame(height: 340)
    }
}
