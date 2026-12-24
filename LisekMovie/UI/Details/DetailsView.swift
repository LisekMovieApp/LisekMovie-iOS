import SwiftUI

/// Page of a film, series or episode: play / resume, favourite, watched, and for a
/// series its seasons and episodes.
struct DetailsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.fileMarks) private var marks
    let itemId: String

    @State private var item: MediaItem?
    @State private var details: ItemDetails?
    @State private var flags = ItemFlags()
    @State private var state: WatchState?
    /// Nil: not known, which never stops playing.
    @State private var file: FileStatus?
    @State private var seasons: [SeasonCard] = []
    @State private var season: Int?
    @State private var episodes: [Episode] = []
    @State private var failed = false
    /// The server keeps players together (feature `syncplay`).
    @State private var canWatchTogether = false
    @State private var together: TogetherItem?

    var body: some View {
        Group {
            if let item {
                content(item)
            } else if failed {
                StateView(kind: .failed) { Task { await load() } }
            } else {
                StateView(kind: .loading)
            }
        }
        .screen()
        .navigationBarTitleDisplayMode(.inline)
        .task { if item == nil { await load() } }
        .task { canWatchTogether = await app.api.has(Together.feature) }
        .sheet(item: $together) { ShareRoomView(itemId: $0.id) }
        .onReceive(NotificationCenter.default.publisher(for: .lisekPlaybackEnded)) { _ in
            Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                await load()
            }
        }
    }

    // MARK: Loading

    private func load() async {
        failed = false
        app.refreshFileMarks()
        do {
            async let media = app.api.mediaItem(itemId)
            async let info = try? app.api.itemDetails(itemId)
            async let itemFlags = try? app.api.itemState(itemId)
            async let watch = try? app.api.watchState(of: itemId)
            async let fileStatus = try? app.api.fileStatus(itemId)
            let loaded = try await media
            details = await info
            flags = await itemFlags ?? ItemFlags()
            state = await watch
            file = await fileStatus
            if loaded.isSeries {
                seasons = (try? await app.api.seasonCards(itemId)) ?? []
                let firstUnwatched = seasons.first(where: { ($0.unwatchedCount ?? 0) > 0 })?.season
                let current = season ?? firstUnwatched ?? seasons.first?.season
                season = current
                if let current { await loadSeason(current) }
            }
            item = loaded
        } catch {
            if item == nil { failed = true }
        }
    }

    private func loadSeason(_ number: Int) async {
        episodes = (try? await app.api.season(itemId, number).episodes) ?? []
    }

    /// The page's own answer is newer than the marks of all cards.
    private var mark: FileMark? { file.map(\.mark) ?? marks.of(itemId) }

    // MARK: Content

    private func content(_ item: MediaItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(item)
                VStack(alignment: .leading, spacing: 16) {
                    actions(item).frame(maxWidth: .infinity)
                    if let mark { FileNote(mark: mark, status: file) }
                    if let video = details?.video?.label, !video.isEmpty {
                        Divider().background(Theme.white10)
                        HStack(spacing: 12) {
                            Text(L.t("video_label")).frame(width: 90, alignment: .leading)
                            Text(video)
                        }
                        .font(.subheadline).foregroundColor(Theme.textBody)
                    }
                    if let tagline = details?.tagline, !tagline.isEmpty {
                        Text(tagline).font(.headline).foregroundColor(Theme.textPrimary)
                    }
                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview).font(.body).foregroundColor(Theme.textBody)
                    }
                    if let genres = details?.genres, !genres.isEmpty {
                        Text(genres.joined(separator: " · ")).font(.subheadline).foregroundColor(Theme.gold)
                    }
                    credits
                    if item.isSeries { seasonSection }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 32)
        }
        .refreshable { await load() }
    }

    private func header(_ item: MediaItem) -> some View {
        VStack(spacing: 12) {
            ZStack(alignment: .top) {
                Color.clear
                    .frame(height: 240)
                    .overlay {
                        RemoteImage(path: item.backdropUrl ?? item.posterUrl).opacity(0.55)
                    }
                    .clipped()
                    .overlay(LinearGradient(colors: [.black.opacity(0.45), .clear, .black],
                                            startPoint: .top, endPoint: .bottom))
                if let path = item.posterUrl, !path.isEmpty {
                    RemoteImage(path: path)
                        .frame(width: 160, height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.white10))
                        .shadow(radius: 12)
                        .padding(.top, 128)
                        .accessibilityHidden(true)
                }
            }
            Text(item.displayTitle)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .foregroundColor(Theme.textPrimary)
                .padding(.horizontal, 16)
            let facts = metadata(item)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    ForEach(facts.indices, id: \.self) { i in
                        Text(facts[i]).font(.footnote).fixedSize()
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(Theme.white10).cornerRadius(4)
                    }
                }
                Text(facts.joined(separator: " · ")).font(.footnote).multilineTextAlignment(.center)
            }
            .foregroundColor(Theme.textPrimary)
            .padding(.horizontal, 16)
        }
    }

    private func metadata(_ item: MediaItem) -> [String] {
        var parts: [String] = []
        if let ep = episodeLabel(season: item.season, episode: item.episode) { parts.append(ep) }
        if let year = item.year { parts.append(String(year)) }
        if let minutes = details?.runtimeMinutes, minutes > 0 {
            parts.append(minutes >= 60 ? L.f("runtime_hours", minutes / 60, minutes % 60) : L.f("runtime_min", minutes))
        }
        if let cert = item.certification, !cert.isEmpty { parts.append(cert) }
        if let rating = details?.rating, rating > 0 { parts.append(String(format: "★ %.1f", rating)) }
        return parts
    }

    @ViewBuilder
    private func actions(_ item: MediaItem) -> some View {
        let playId = item.isSeries ? seriesPlayId : item.id
        let missing = !item.isSeries && mark == .missing
        let resuming = !item.isSeries && !missing && (state?.inProgress ?? false)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let playId {
                    Button {
                        PlayerPresenter.play(app, itemId: playId)
                    } label: {
                        Label(resuming ? L.t("resume") : L.t("play"), systemImage: "play.fill")
                    }
                    .buttonStyle(GoldButtonStyle())
                    .disabled(missing)
                    .opacity(missing ? 0.4 : 1)
                    .accessibilityHint(missing ? L.t("file_play_unavailable") : "")
                }
                if resuming {
                    Button {
                        PlayerPresenter.play(app, itemId: item.id, startOver: true)
                    } label: {
                        Image(systemName: "gobackward")
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(L.t("start_over"))
                }
                Button {
                    toggle(favorite: !(flags.favorite ?? false))
                } label: {
                    Image(systemName: flags.favorite == true ? "heart.fill" : "heart")
                        .foregroundColor(flags.favorite == true ? Theme.gold : Theme.textPrimary)
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityLabel(L.t("favorite"))
                if !item.isSeries {
                    Button {
                        toggle(watched: !(flags.watched ?? false))
                    } label: {
                        Image(systemName: flags.watched == true ? "checkmark.circle.fill" : "checkmark.circle")
                            .foregroundColor(flags.watched == true ? Theme.gold : Theme.textPrimary)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(L.t("watched"))
                    if !missing { DownloadButton(make: { newDownload(item) }, itemId: item.id) }
                }
            }
            if !item.isSeries, !missing, canWatchTogether {
                Button { together = TogetherItem(id: item.id) } label: {
                    Label(L.t("together_watch"), systemImage: "person.2.fill")
                }
                .buttonStyle(SoftButtonStyle())
            }
            if !item.isSeries { FormatNote(itemId: item.id) }
            if resuming, let state {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressLine(value: state.progress).frame(maxWidth: 240)
                    Text(L.f("minutes_left", state.minutesLeft)).font(.caption).foregroundColor(Theme.textMuted)
                }
            }
        }
    }

    private func newDownload(_ item: MediaItem) -> Download? {
        guard let server = app.session?.server.id else { return nil }
        return Download(
            itemId: item.id, serverId: server, title: item.displayTitle,
            season: item.season, episode: item.episode, imagePath: item.posterUrl
        )
    }

    private func newDownload(_ episode: Episode) -> Download? {
        guard let server = app.session?.server.id else { return nil }
        return Download(
            itemId: episode.id, serverId: server, title: episode.title ?? "", seriesTitle: item?.displayTitle,
            season: season, episode: episode.episode, imagePath: item?.posterUrl
        )
    }

    /// The first season with something unwatched, else the first one (as the web panel).
    private var seriesPlayId: String? {
        let pick = seasons.first { ($0.unwatchedCount ?? 0) > 0 && !($0.playId ?? "").isEmpty }
            ?? seasons.first { !($0.playId ?? "").isEmpty }
        return pick?.playId
    }

    private func toggle(favorite: Bool? = nil, watched: Bool? = nil) {
        let before = flags
        if let favorite { flags.favorite = favorite }
        if let watched { flags.watched = watched }
        Task {
            do {
                try await app.api.setState(itemId, FlagsRequest(watched: watched, favorite: favorite))
                if watched != nil { state = try? await app.api.watchState(of: itemId) }
            } catch {
                flags = before
            }
        }
    }

    @ViewBuilder
    private var credits: some View {
        let directors = (details?.directors ?? []).compactMap(\.name)
        let writers = (details?.writers ?? []).compactMap(\.name)
        let studios = details?.studios ?? []
        VStack(alignment: .leading, spacing: 6) {
            if !directors.isEmpty { creditLine("director", directors) }
            if !writers.isEmpty { creditLine("writers", writers) }
            if !studios.isEmpty { creditLine("studios", studios) }
        }
    }

    private func creditLine(_ key: String, _ names: [String]) -> some View {
        (Text(L.t(key) + ": ").foregroundColor(Theme.textSubtle) + Text(names.joined(separator: ", ")).foregroundColor(Theme.textBody))
            .font(.footnote)
    }

    // MARK: Seasons

    @ViewBuilder
    private var seasonSection: some View {
        if !seasons.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Menu {
                    ForEach(seasons) { card in
                        Button(seasonName(card)) {
                            season = card.season
                            Task { await loadSeason(card.season) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(seasonName(seasons.first { $0.season == season } ?? seasons[0]))
                            .font(.title3.weight(.bold))
                        Image(systemName: "chevron.down").font(.footnote.weight(.bold))
                    }
                    .foregroundColor(Theme.textPrimary)
                }
                LazyVStack(spacing: 14) {
                    ForEach(episodes) { episode in
                        let missing = marks.of(episode.id) == .missing
                        HStack(spacing: 8) {
                            Button {
                                PlayerPresenter.play(app, itemId: episode.id)
                            } label: {
                                EpisodeRow(episode: episode)
                            }
                            .buttonStyle(.plain)
                            .disabled(missing)
                            .accessibilityHint(missing ? L.t("file_play_unavailable") : "")
                            .contextMenu {
                                if canWatchTogether, !missing {
                                    Button { together = TogetherItem(id: episode.id) } label: {
                                        Label(L.t("together_watch"), systemImage: "person.2.fill")
                                    }
                                }
                            }
                            if !missing { DownloadButton(make: { newDownload(episode) }, itemId: episode.id) }
                        }
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    private func seasonName(_ card: SeasonCard) -> String {
        if let name = card.name, !name.isEmpty { return name }
        return card.season == 0 ? L.t("specials") : L.f("season_n", card.season)
    }
}

/// One episode: thumbnail with progress, number, title and overview.
struct EpisodeRow: View {
    let episode: Episode

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottom) {
                RemoteImage(path: episode.thumbUrl)
                if let progress = episode.progress { ProgressLine(value: progress) }
            }
            .frame(width: 140, height: 79)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) { CardMarks(itemId: episode.id) }
            .overlay(alignment: .topTrailing) {
                if episode.watched == true {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Theme.gold)
                        .background(Circle().fill(Color.black))
                        .padding(4)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(episode.number) · \(episode.title ?? "")")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(2)
                if let minutes = episode.runtimeMinutes, minutes > 0 {
                    Text(L.f("runtime_min", minutes)).font(.caption).foregroundColor(Theme.textSubtle)
                }
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview).font(.caption).foregroundColor(Theme.textMuted).lineLimit(3)
                }
                FormatNote(itemId: episode.id)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
