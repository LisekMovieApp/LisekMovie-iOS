import SwiftUI

/// Live television: channels with what is on, by group.
struct LiveTvView: View {
    @EnvironmentObject private var app: AppModel
    @State private var channels: [LiveChannel]?
    @State private var group: String?
    @State private var failed = false
    @State private var now = Date()

    var body: some View {
        ScrollView {
            if let channels {
                let shown = channels.filter { group == nil || $0.groupTitle == group }
                VStack(alignment: .leading, spacing: 16) {
                    groups(channels)
                    if channels.isEmpty {
                        Text(L.t("live_no_channels")).foregroundColor(Theme.textMuted).frame(maxWidth: .infinity).padding(32)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 260), spacing: 12, alignment: .top)], spacing: 18) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { n, channel in
                            Button { PlayerPresenter.play(app, shown, at: n) } label: { ChannelCard(channel: channel, now: now) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 12)
            } else if failed {
                VStack(spacing: 12) {
                    Text(L.t("live_load_failed")).foregroundColor(Theme.textMuted)
                    StateView(kind: .failed) { Task { await load() } }
                }
            } else {
                StateView(kind: .loading)
            }
        }
        .screen()
        .navigationTitle(L.t("nav_live_tv"))
        .refreshable { await load() }
        .task {
            // The guide moves on while the screen is open.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    @ViewBuilder
    private func groups(_ channels: [LiveChannel]) -> some View {
        let names = channels.compactMap(\.groupTitle).filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if names.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(title: L.t("live_all_channels"), selected: group == nil) { group = nil }
                    ForEach(names, id: \.self) { name in Chip(title: name, selected: group == name) { group = name } }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func load() async {
        failed = false
        do {
            channels = try await app.api.liveChannels()
            if let group, channels?.contains(where: { $0.groupTitle == group }) != true { self.group = nil }
            now = Date()
        } catch {
            failed = channels == nil && !Task.isCancelled
        }
    }
}

private struct ChannelCard: View {
    let channel: LiveChannel
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottom) {
                Theme.surface
                if channel.logoUrl != nil {
                    RemoteImage(path: channel.logoUrl, contentMode: .fit).padding(18)
                } else {
                    Text(channel.name ?? "").font(.headline).foregroundColor(Theme.textPrimary)
                        .multilineTextAlignment(.center).padding(10).frame(maxHeight: .infinity)
                }
                if let progress = channel.now?.progress(at: now) { ProgressLine(value: progress).padding(8) }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            Text(channel.title).font(.subheadline.weight(.medium)).foregroundColor(Theme.textPrimary).lineLimit(1)
            Text(channel.now?.title.map { L.t("live_now") + ": " + $0 } ?? L.t("live_no_guide"))
                .font(.caption).foregroundColor(Theme.textMuted).lineLimit(1)
            if let next = channel.next, let title = next.title, let start = next.start {
                Text(L.f("live_next_up", start.formatted(date: .omitted, time: .shortened), title))
                    .font(.caption).foregroundColor(Theme.textSubtle).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
