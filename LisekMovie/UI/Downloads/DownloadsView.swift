import SwiftUI

/// Films and episodes saved on this phone; plays them without a connection.
struct DownloadsView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var downloads = Downloads.shared
    @State private var deleting: Download?

    private var mine: [Download] {
        downloads.items
            .filter { $0.serverId == app.session?.server.id }
            .sorted { ($0.seriesTitle ?? $0.title, $0.season ?? 0, $0.episode ?? 0) < ($1.seriesTitle ?? $1.title, $1.season ?? 0, $1.episode ?? 0) }
    }

    var body: some View {
        Group {
            if mine.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "arrow.down.circle").font(.system(size: 44)).foregroundColor(Theme.gold)
                    Text(L.t("downloads_empty")).multilineTextAlignment(.center).foregroundColor(Theme.textBody)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        ForEach(mine) { d in
                            row(d)
                                .listRowBackground(Theme.surface)
                                .swipeActions { Button(L.t("delete")) { deleting = d }.tint(Theme.error) }
                        }
                    } footer: {
                        Text(L.f("downloads_space", Download.sizeText(downloads.usedBytes), Download.sizeText(downloads.freeBytes)))
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .screen()
        .navigationTitle(L.t("downloads_title"))
        .confirmationDialog(
            L.f("download_delete_title", deleting?.title ?? ""),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button(L.t("delete"), role: .destructive) {
                if let deleting { downloads.remove(deleting.id) }
                deleting = nil
            }
            Button(L.t("cancel"), role: .cancel) { deleting = nil }
        } message: {
            Text(L.t("download_delete_body"))
        }
        .onAppear { downloads.refresh() }
    }

    private func row(_ d: Download) -> some View {
        Button {
            switch d.status {
            case .done: PlayerPresenter.play(app, d)
            case .failed, .waiting: downloads.retry(d)
            default: break
            }
        } label: {
            HStack(spacing: 12) {
                poster(d)
                VStack(alignment: .leading, spacing: 4) {
                    if let series = d.seriesTitle { Text(series).font(.caption).foregroundColor(Theme.textMuted) }
                    Text(d.line).font(.subheadline.weight(.semibold)).foregroundColor(Theme.textPrimary).lineLimit(2)
                    Text(status(d)).font(.caption).foregroundColor(d.status == .failed ? Theme.error : Theme.textMuted)
                    if d.status == .running { ProgressLine(value: downloads.fraction(d)) }
                    if d.status == .done, let progress = d.watchProgress { ProgressLine(value: progress) }
                }
                Spacer(minLength: 0)
                if d.status == .done { Image(systemName: "play.fill").foregroundColor(Theme.gold).accessibilityHidden(true) }
                if d.status == .failed || d.status == .waiting {
                    Image(systemName: "arrow.clockwise").foregroundColor(Theme.gold).accessibilityLabel(L.t("download_retry"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func poster(_ d: Download) -> some View {
        ZStack {
            Theme.surfaceRaised
            if d.status == .done, let picture = UIImage(contentsOfFile: downloads.files.poster(d).path) {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "film").foregroundColor(Theme.textSubtle)
            }
        }
        .frame(width: 48, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private func status(_ d: Download) -> String {
        switch d.status {
        case .queued: return L.t("download_queued")
        case .running:
            return L.f("download_progress", Download.sizeText(downloads.arrived[d.id] ?? 0), Download.sizeText(d.sizeBytes))
        case .waiting: return L.t("download_waiting")
        case .failed: return Downloads.reason(d.error, d.fileName) ?? L.t("download_failed")
        case .done:
            let size = Download.sizeText(d.sizeBytes)
            if d.watched { return size + " · " + L.t("watched") }
            return d.pendingSync ? size + " · " + L.t("downloads_not_synced") : size
        }
    }
}

/// Saves a film or episode on the phone, shows how far it is, and deletes it again.
/// Not there when the account may not download. For a file the phone cannot open it says so
/// (with `FormatNote` next to it), and a tap tells more.
struct DownloadButton: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var downloads = Downloads.shared
    let make: () -> Download?
    let itemId: String
    @State private var allowed = false
    @State private var asking = false
    @State private var confirming = false

    var body: some View {
        ZStack {
            // Without anything inside, `task` below would never run and the button never come.
            Color.clear.frame(width: 0, height: 0)
            if let d = downloads.download(itemId) {
                Button { confirming = true } label: { icon(d) }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(L.t(d.status == .done ? "download_delete" : "download_cancel"))
            } else if allowed {
                let closed = downloads.closedFormat(itemId)
                Button(action: add) {
                    if asking {
                        ProgressView()
                    } else if closed != nil {
                        Image(systemName: "iphone.slash").foregroundColor(Theme.textMuted)
                    } else {
                        Image(systemName: "arrow.down.to.line")
                    }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(asking)
                .accessibilityLabel(closed.map { L.f("download_format_note", $0) } ?? L.t("download"))
            }
        }
        .task {
            allowed = await app.canDownload()
            if allowed, downloads.download(itemId) == nil { await downloads.learnFormat(itemId) }
        }
        .confirmationDialog(
            L.f("download_delete_title", downloads.download(itemId)?.title ?? ""),
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button(L.t("delete"), role: .destructive) {
                if let d = downloads.download(itemId) { downloads.remove(d.id) }
            }
            Button(L.t("cancel"), role: .cancel) {}
        } message: {
            Text(L.t("download_delete_body"))
        }
    }

    @ViewBuilder
    private func icon(_ d: Download) -> some View {
        switch d.status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.gold)
        case .failed: Image(systemName: "exclamationmark.circle").foregroundColor(Theme.error)
        default:
            ZStack {
                Circle().stroke(Theme.border, lineWidth: 3)
                Circle().trim(from: 0, to: downloads.fraction(d))
                    .stroke(Theme.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 20, height: 20)
        }
    }

    private func add() {
        guard let download = make() else { return }
        asking = true
        Task {
            do {
                try await downloads.add(download)
            } catch {
                app.alert = (error as? UserMessage)?.text ?? L.t("download_failed")
            }
            asking = false
        }
    }
}

/// Why a title cannot be downloaded, under it: its format does not open on an iPhone.
struct FormatNote: View {
    @ObservedObject private var downloads = Downloads.shared
    let itemId: String

    var body: some View {
        if let format = downloads.closedFormat(itemId), downloads.download(itemId) == nil {
            Label(L.f("download_format_note", format), systemImage: "iphone.slash")
                .font(.caption)
                .foregroundColor(Theme.textMuted)
                // The button next to it already says so.
                .accessibilityHidden(true)
        }
    }
}
