import SwiftUI

/// The account's libraries of all kinds.
struct LibrariesView: View {
    @EnvironmentObject private var app: AppModel
    @State private var libraries: [Library]?
    @State private var liveTv = false
    @State private var failed = false

    var body: some View {
        Group {
            if let libraries {
                if libraries.isEmpty, !liveTv {
                    StateView(kind: .empty)
                } else {
                    List {
                        ForEach(libraries) { row($0.name ?? "", icon($0), .library($0), subtitle: $0.navSubtitle) }
                        if liveTv { row(L.t("nav_live_tv"), "antenna.radiowaves.left.and.right", .liveTv) }
                    }
                    .scrollContentBackground(.hidden)
                }
            } else if failed {
                StateView(kind: .failed) { Task { await load() } }
            } else {
                StateView(kind: .loading)
            }
        }
        .screen()
        .navigationTitle(L.t("nav_libraries"))
        .task { if libraries == nil { await load() } }
        .refreshable { await load() }
    }

    private func row(_ name: String, _ icon: String, _ route: Route, subtitle: String? = nil) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundColor(Theme.gold).frame(width: 28)
                Text(name).foregroundColor(Theme.textPrimary)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundColor(Theme.gold.opacity(0.7)).lineLimit(1)
                }
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(Theme.surface)
    }

    private func icon(_ library: Library) -> String {
        switch library.kind {
        case .music?: return "music.note"
        case .audiobooks?: return "headphones"
        case .ebooks?: return "book"
        default: return library.libraryType == "tv_shows" ? "tv" : "film"
        }
    }

    private func load() async {
        failed = false
        async let live = app.api.liveTvAvailable()
        do {
            libraries = try await app.api.libraries().filter { $0.kind != nil }
        } catch {
            if libraries == nil { failed = true }
        }
        liveTv = await live
    }
}

/// Poster grid of one library, page by page, with sort and a title filter.
struct LibraryView: View {
    @EnvironmentObject private var app: AppModel
    let library: Library

    @State private var items: [MediaItem] = []
    @State private var seenIDs: Set<String> = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var loading = false
    @State private var failed = false
    @State private var sort: LibrarySort = .titleAsc
    @State private var query = ""
    @State private var generation = 0

    private let pageSize = 60
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)]

    var body: some View {
        Group {
            if items.isEmpty && failed {
                StateView(kind: .failed) { Task { await reload() } }
            } else if items.isEmpty && loading {
                StateView(kind: .loading)
            } else if items.isEmpty && !hasMore {
                StateView(kind: .empty)
            } else {
                grid
            }
        }
        .screen()
        .navigationTitle(library.name ?? "")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L.t("filter_title"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker(L.t("sort"), selection: $sort) {
                        ForEach(LibrarySort.allCases) { s in Text(L.t(s.labelKey)).tag(s) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
            }
        }
        .task(id: "\(sort.rawValue)|\(query)") {
            // Typing: wait a moment so every key does not start a request.
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
            guard !Task.isCancelled else { return }
            app.refreshFileMarks()
            await reload()
        }
    }

    private var grid: some View {
        ScrollView {
            LibrarySubtitle(library: library).padding(.top, 8)
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(items) { item in
                    NavigationLink(value: Route.details(item.id)) {
                        GridPoster(item: item)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if item.id == items.last?.id { Task { await loadMore(generation) } }
                    }
                }
            }
            .padding(16)
            if loading { ProgressView().tint(Theme.gold).padding() }
        }
    }

    private func reload() async {
        generation += 1
        items = []
        seenIDs.removeAll(keepingCapacity: false)
        page = 0
        hasMore = true
        failed = false
        loading = false
        await loadMore(generation)
    }

    /// Next page; `gen` drops answers of a sort or filter that changed meanwhile.
    private func loadMore(_ gen: Int) async {
        guard hasMore, !loading, gen == generation else { return }
        loading = true
        do {
            let next = page + 1
            let result = try await app.api.libraryItems(library.id, page: next, pageSize: pageSize, sort: sort, query: query)
            guard gen == generation else { return }
            let additions = (result.items ?? []).filter { seenIDs.insert($0.id).inserted }
            items.append(contentsOf: additions)
            page = next
            hasMore = result.hasMore && !(result.items ?? []).isEmpty
            loading = false
        } catch {
            guard gen == generation else { return }
            loading = false
            if Task.isCancelled { return }
            failed = true
            hasMore = false
        }
    }
}

/// The library's subtitle under its name, behind a gold line (web LibraryTitle).
struct LibrarySubtitle: View {
    let library: Library

    var body: some View {
        if let subtitle = library.subtitleText {
            HStack(spacing: 8) {
                Capsule().fill(Theme.gold.opacity(0.5)).frame(width: 2, height: 12)
                Text(subtitle).font(.subheadline).foregroundColor(Theme.textMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
        }
    }
}

/// Poster that fills its grid cell.
struct GridPoster: View {
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(RemoteImage(path: item.posterUrl))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(alignment: .topLeading) { CardMarks(itemId: item.id) }
            Text(item.displayTitle)
                .font(.caption.weight(.medium))
                .foregroundColor(Theme.textBody)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}
