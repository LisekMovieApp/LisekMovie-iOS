import AVFoundation
import UIKit
import SwiftUI

/// Hands the system's download events over while the app is closed.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Downloads.sessionName else { return completionHandler() }
        Downloads.shared.eventsHandled = completionHandler
    }
}

@main
struct LisekMovieApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppModel()

    init() {
        // Sound plays with the silent switch on, and continues in Picture in Picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        Theme.applyAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .tint(Theme.gold)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if app.session == nil {
                NavigationStack { ServersView() }
            } else {
                MainTabs().id(app.rebuilt).environment(\.fileMarks, app.fileMarks)
            }
        }
        .id(app.language + (app.session?.server.id ?? "-"))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            let cache = app.api.artworkCache
            Task { await cache.trimMemory() }
        }
        .onAppear { updateRemote(phase) }
        .onChange(of: phase) { updateRemote($0) }
        .onChange(of: app.session?.server.id) { _ in updateRemote(phase) }
        .alert(app.alert ?? "", isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Commands arrive only while the app is on the screen.
    private func updateRemote(_ phase: ScenePhase) {
        if phase == .active {
            Downloads.shared.refresh()
            app.refreshFileMarks()
        }
        app.remote.update(serverId: app.session?.server.id, visible: phase != .background)
    }
}

struct MainTabs: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        TabView(selection: $app.tab) {
            NavigationStack { HomeView().withRoutes() }
                .safeAreaInset(edge: .bottom, spacing: 0) { AudioBar(music: app.music, book: app.book) }
                .tabItem { Label(L.t("nav_home"), systemImage: "house.fill") }
                .tag(MainTab.home)
            NavigationStack { LibrariesView().withRoutes() }
                .safeAreaInset(edge: .bottom, spacing: 0) { AudioBar(music: app.music, book: app.book) }
                .tabItem { Label(L.t("nav_libraries"), systemImage: "rectangle.stack.fill") }
                .tag(MainTab.libraries)
            NavigationStack { SearchView().withRoutes() }
                .safeAreaInset(edge: .bottom, spacing: 0) { AudioBar(music: app.music, book: app.book) }
                .tabItem { Label(L.t("nav_search"), systemImage: "magnifyingglass") }
                .tag(MainTab.search)
            NavigationStack { DownloadsView() }
                .safeAreaInset(edge: .bottom, spacing: 0) { AudioBar(music: app.music, book: app.book) }
                .tabItem { Label(L.t("downloads_title"), systemImage: "arrow.down.circle.fill") }
                .tag(MainTab.downloads)
            NavigationStack { SettingsView() }
                .safeAreaInset(edge: .bottom, spacing: 0) { AudioBar(music: app.music, book: app.book) }
                .tabItem { Label(L.t("nav_settings"), systemImage: "gearshape.fill") }
                .tag(MainTab.settings)
        }
    }
}

/// Screens a tab can push.
enum Route: Hashable {
    case details(String)
    case library(Library)
    case album(String)
    case artist(String)
    case playlist(String)
    case audiobook(String)
    case ebook(String)
    case liveTv
}

extension View {
    func withRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .details(let id): DetailsView(itemId: id)
            case .library(let library):
                switch library.kind {
                case .music?: MusicLibraryView(library: library)
                case .audiobooks?: AudiobooksView(library: library)
                case .ebooks?: EbooksView(library: library)
                default: LibraryView(library: library)
                }
            case .album(let id): AlbumView(id: id)
            case .artist(let id): ArtistView(id: id)
            case .playlist(let id): PlaylistView(id: id)
            case .audiobook(let id): AudiobookView(id: id)
            case .ebook(let id): EbookView(id: id)
            case .liveTv: LiveTvView()
            }
        }
    }
}
