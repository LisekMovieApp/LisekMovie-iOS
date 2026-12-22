import SwiftUI

/// The audiobook player: controls, speed, sleep timer, chapters and bookmarks.
struct BookPlayerView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var book: BookPlayer

    private enum Panel: String, Identifiable {
        case chapters, bookmarks
        var id: String { rawValue }
    }
    @State private var panel: Panel?

    var body: some View {
        if let detail = book.detail {
            NavigationStack {
                VStack(spacing: 18) {
                    PlayerCover(picture: book.cover, icon: "headphones").frame(maxWidth: 340, maxHeight: .infinity)
                    VStack(spacing: 4) {
                        Text(detail.book.title ?? "").font(.title3.bold()).foregroundColor(Theme.textPrimary).lineLimit(2).multilineTextAlignment(.center)
                        if let n = detail.chapter(at: book.position), let title = detail.chapters[n].title {
                            Text(title).font(.subheadline).foregroundColor(Theme.gold).lineLimit(1)
                        }
                        Text(detail.book.author ?? "").font(.subheadline).foregroundColor(Theme.textMuted).lineLimit(1)
                        if book.failed { Text(L.t("music_player_failed")).font(.footnote).foregroundColor(Theme.error) }
                    }
                    AudioSeekBar(position: book.position, length: detail.duration) { book.seek(to: $0) }
                    controls(detail)
                    tools
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .screen()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "chevron.down") }.accessibilityLabel(L.t("close"))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { book.stop() } label: { Image(systemName: "xmark") }.accessibilityLabel(L.t("music_close"))
                    }
                }
            }
            .sheet(item: $panel) { panel in
                NavigationStack { list(panel, detail) }
                    .presentationDetents([.medium, .large])
                    .preferredColorScheme(.dark)
            }
        }
    }

    private func controls(_ detail: AudiobookDetail) -> some View {
        HStack(spacing: 6) {
            if !detail.chapters.isEmpty {
                RoundButton(icon: "backward.end.fill", label: L.t("books_prev_chapter"), size: 20) { book.previousTrack() }
            }
            RoundButton(icon: "gobackward.15", label: L.t("books_skip_back"), size: 28) { book.skip(-BookPlayer.back) }
            ZStack {
                RoundButton(icon: book.playing ? "pause.circle.fill" : "play.circle.fill", label: L.t(book.playing ? "player_pause" : "player_play"), size: 60, on: true) {
                    book.playing ? book.pause() : book.resume()
                }
                .opacity(book.buffering ? 0.3 : 1)
                if book.buffering { ProgressView() }
            }
            RoundButton(icon: "goforward.30", label: L.t("books_skip_forward"), size: 28) { book.skip(BookPlayer.forward) }
            if !detail.chapters.isEmpty {
                RoundButton(icon: "forward.end.fill", label: L.t("books_next_chapter"), size: 20) { book.nextTrack() }
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 12) {
            Menu {
                Picker(L.t("books_speed"), selection: Binding(get: { book.speed }, set: { book.setSpeed($0) })) {
                    ForEach(BookSpeed.choices, id: \.self) { Text(BookSpeed.label($0)).tag($0) }
                }
            } label: {
                Text(BookSpeed.label(book.speed)).font(.headline).foregroundColor(book.speed == 1 ? Theme.textPrimary : Theme.gold).frame(minWidth: 48, minHeight: 48)
            }
            .accessibilityLabel(L.t("books_speed"))
            .accessibilityValue(BookSpeed.label(book.speed))
            Menu {
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    Button(L.f("runtime_min", minutes)) { book.setSleep(.at(Date().addingTimeInterval(Double(minutes) * 60))) }
                }
                Button(L.t("books_sleep_chapter")) { book.setSleep(.endOfChapter) }
                if book.sleep != nil { Button(L.t("books_sleep_off"), role: .destructive) { book.setSleep(nil) } }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: book.sleep == nil ? "moon" : "moon.fill")
                    if case .at(let time)? = book.sleep {
                        Text(timerInterval: Date()...max(time, Date()), countsDown: true).font(.caption.monospacedDigit()).frame(width: 44)
                    }
                }
                .foregroundColor(book.sleep == nil ? Theme.textPrimary : Theme.gold)
                .frame(minWidth: 48, minHeight: 48)
            }
            .accessibilityLabel(L.t("books_sleep"))
            RoundButton(icon: "list.bullet", label: L.t("books_chapters"), size: 20) { panel = .chapters }
            RoundButton(icon: "bookmark", label: L.t("books_bookmarks"), size: 20) { panel = .bookmarks }
        }
    }

    private func list(_ panel: Panel, _ detail: AudiobookDetail) -> some View {
        List {
            switch panel {
            case .chapters:
                if detail.chapters.isEmpty { Text(L.t("books_no_chapters")).foregroundColor(Theme.textMuted) }
                let now = detail.chapter(at: book.position)
                ForEach(Array(detail.chapters.enumerated()), id: \.offset) { n, chapter in
                    ChapterRow(number: n + 1, chapter: chapter, current: n == now) {
                        book.seek(to: chapter.startSeconds)
                        self.panel = nil
                    }
                }
            case .bookmarks:
                Button {
                    run { try await book.addBookmark() }
                } label: {
                    Label(L.f("books_add_bookmark", clock(book.position)), systemImage: "plus")
                }
                if detail.bookmarks.isEmpty { Text(L.t("books_no_bookmarks")).foregroundColor(Theme.textMuted) }
                ForEach(detail.bookmarks) { mark in
                    Button {
                        book.seek(to: mark.positionSeconds)
                        self.panel = nil
                    } label: {
                        HStack {
                            Text(clock(mark.positionSeconds)).monospacedDigit()
                            if let note = mark.note { Text(note).foregroundColor(Theme.textMuted).lineLimit(2) }
                        }
                        .foregroundColor(Theme.textPrimary)
                    }
                    .swipeActions {
                        Button(L.t("delete"), role: .destructive) { run { try await book.delete(mark) } }
                            .accessibilityLabel(L.t("books_delete_bookmark"))
                    }
                }
            }
        }
        .navigationTitle(L.t(panel == .chapters ? "books_chapters" : "books_bookmarks"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button(L.t("close")) { self.panel = nil } }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { app.alert = L.t("music_action_failed") }
        }
    }
}
