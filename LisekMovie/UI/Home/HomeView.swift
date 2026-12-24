import SwiftUI

/// Start page of the web panel: hero, continue watching and the server's rows.
struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.fileMarks) private var marks
    @State private var feed: HomeFeed?
    @State private var continueWatching: [WatchState] = []
    @State private var failed = false
    /// The server keeps players together (feature `syncplay`).
    @State private var canWatchTogether = false
    @State private var joining = false
    @State private var requestedRefresh = 0
    @State private var finishedRefresh: Int?
    /// The "still in development" card was closed (shown once, until then).
    @AppStorage("dev_notice_dismissed") private var devNoticeDismissed = false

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
            ToolbarItem(placement: .primaryAction) {
                if canWatchTogether {
                    Button { joining = true } label: { Image(systemName: "person.2") }
                        .accessibilityLabel(L.t("together_menu"))
                }
            }
        }
        .sheet(isPresented: $joining) { JoinRoomView() }
        .task { canWatchTogether = await app.api.has(Together.feature) }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: requestedRefresh) {
            let revision = requestedRefresh
            guard feed == nil || revision != finishedRefresh else { return }
            if revision != 0 && revision != finishedRefresh {
                do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            }
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .lisekPlaybackEnded)) { _ in
            requestedRefresh &+= 1
        }
    }

    private func load() async {
        let revision = requestedRefresh
        failed = false
        app.refreshFileMarks()
        async let home = app.api.home()
        async let list = app.api.watchList()
        do {
            let loaded = try await home
            guard !Task.isCancelled, revision == requestedRefresh else { return }
            feed = loaded
            let states = try? await list
            guard !Task.isCancelled, revision == requestedRefresh else { return }
            if let states { continueWatching = states.filter(\.inProgress) }
            finishedRefresh = revision
        } catch {
            if !Task.isCancelled && feed == nil { failed = true }
        }
    }

    /// Tells the user the app is still in active development and bugs can
    /// happen; Settings keeps the same note under the version.
    private var devNotice: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(L.t("dev_notice_bar"))
                .font(.subheadline)
                .foregroundColor(Theme.gold)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L.t("dev_notice_ok")) { devNoticeDismissed = true }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.textPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .padding(.horizontal, 16)
    }

    private func content(_ feed: HomeFeed) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if !feed.slides.isEmpty {
                    HeroView(items: feed.slides)
                        .id(feed.slides.map(\.id))
                }
                if !devNoticeDismissed {
                    devNotice
                }
                if !continueWatching.isEmpty {
                    MediaRow(title: L.t("row_continue")) {
                        ForEach(continueWatching) { entry in
                            Group {
                                // A title whose file is gone opens its page, which says so.
                                if marks.of(entry.id) == .missing {
                                    NavigationLink(value: Route.details(entry.id)) { continueCard(entry) }
                                } else {
                                    Button { PlayerPresenter.play(app, itemId: entry.id) } label: { continueCard(entry) }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                row("row_recently_added", feed.recentlyAdded)
                row("row_top10", feed.top10)
                row("row_recommended", feed.recommended)
                row("row_popular", feed.popular)
            }
            .padding(.bottom, 24)
        }
        .refreshable { await load() }
    }

    private func continueCard(_ entry: WatchState) -> some View {
        LandscapeCard(
            imagePath: "/api/media/\(entry.id)/backdrop",
            title: entry.title ?? "",
            caption: caption(entry),
            progress: entry.progress,
            itemId: entry.id
        )
    }

    @ViewBuilder
    private func row(_ titleKey: String, _ items: [MediaItem]?) -> some View {
        if let items, !items.isEmpty {
            MediaRow(title: L.t(titleKey)) {
                ForEach(items) { item in
                    NavigationLink(value: Route.details(item.id)) {
                        if titleKey == "row_top10" {
                            PosterCard(item: item)
                        } else {
                            LandscapeCard(imagePath: item.backdropUrl ?? item.posterUrl,
                                          title: item.displayTitle, caption: "", progress: nil, badge: item.badge, itemId: item.id)
                        }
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

private extension HomeFeed {
    var slides: [MediaItem] {
        var candidates = [hero].compactMap { $0 }
        candidates += recommended ?? []
        candidates += popular ?? []
        candidates += recentlyAdded ?? []
        var seen = Set<String>()
        return Array(candidates.filter { seen.insert($0.id).inserted }.prefix(5))
    }
}

private struct HeroView: View {
    let items: [MediaItem]
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var index = 0
    @State private var paused = false
    @Environment(\.displayScale) private var scale
    @State private var logo: UIImage?
    private var item: MediaItem { items[index] }
    private var rotating: Bool { items.count > 1 && !paused && !reduceMotion && !voiceOver && phase == .active }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if items.count > 1 {
                HStack(spacing: 0) {
                    Spacer()
                    if !reduceMotion && !voiceOver {
                        Button { paused.toggle() } label: {
                            Image(systemName: paused ? "play.fill" : "pause.fill")
                                .font(.caption).frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color.white.opacity(0.35)))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text(L.t(paused ? "hero_resume" : "hero_pause")))
                    }
                    ForEach(items.indices, id: \.self) { i in
                        Button { paused = true; index = i } label: {
                            Capsule().fill(i == index ? Theme.gold : Color.white.opacity(0.4))
                                .frame(width: i == index ? 32 : 12, height: 6)
                                .padding(.horizontal, 4).frame(height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text(items[i].displayTitle))
                        .accessibilityAddTraits(i == index ? .isSelected : [])
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 80)
            if let logo {
                Image(uiImage: logo).resizable().scaledToFit()
                    .frame(maxWidth: 280, maxHeight: 84, alignment: .leading)
                    .accessibilityLabel(Text(item.displayTitle))
            } else {
                Text(item.displayTitle).font(.largeTitle.weight(.heavy)).lineLimit(2)
            }
            Text([item.year.map { String($0) }, L.t(item.isSeries ? "hero_series" : "hero_movie")]
                .compactMap { $0 }.joined(separator: " · ")).font(.subheadline.weight(.semibold))
            if let overview = item.overview, !overview.isEmpty {
                Text(overview).font(.subheadline).lineLimit(3)
            }
            HStack(spacing: 8) {
                if !item.isSeries {
                    Button { PlayerPresenter.play(app, itemId: item.id) } label: {
                        Label(L.t("play"), systemImage: "play.fill")
                    }
                    .buttonStyle(GoldButtonStyle()).fixedSize(horizontal: true, vertical: false)
                }
                NavigationLink(value: Route.details(item.id)) {
                    Label(L.t("more_info"), systemImage: "info.circle")
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
        .foregroundColor(Theme.textPrimary)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 460, alignment: .bottomLeading)
        .background {
            GeometryReader { geo in
                RemoteImage(path: item.backdropUrl ?? item.posterUrl)
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
                    .overlay(LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.75), .black],
                                            startPoint: .top, endPoint: .bottom))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { drag in
            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
            paused = true
            index = (index + (drag.translation.width < 0 ? 1 : -1) + items.count) % items.count
        })
        .task(id: rotating ? item.id : nil) {
            guard rotating else { return }
            do { try await Task.sleep(nanoseconds: 9_000_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            index = (index + 1) % items.count
        }
        .task(id: item.id) {
            logo = nil
            guard let url = app.api.absolute(item.logoUrl) else { return }
            let target = ArtworkTarget(size: CGSize(width: 280, height: 84), scale: scale, fill: false)
            let image = await app.api.artwork(url, target: target)
            if !Task.isCancelled { logo = image }
        }
    }
}
