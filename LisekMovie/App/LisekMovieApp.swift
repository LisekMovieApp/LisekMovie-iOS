import AVFoundation
import UIKit
import SwiftUI

@main
struct LisekMovieApp: App {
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

    var body: some View {
        Group {
            if app.session == nil {
                NavigationStack { ServersView() }
            } else {
                MainTabs()
            }
        }
        .id(app.language + (app.session?.server.id ?? "-"))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            let cache = app.api.artworkCache
            Task { await cache.trimMemory() }
        }
        .alert(app.alert ?? "", isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            NavigationStack { HomeView().withRoutes() }
                .tabItem { Label(L.t("nav_home"), systemImage: "house.fill") }
            NavigationStack { LibrariesView().withRoutes() }
                .tabItem { Label(L.t("nav_libraries"), systemImage: "rectangle.stack.fill") }
            NavigationStack { SearchView().withRoutes() }
                .tabItem { Label(L.t("nav_search"), systemImage: "magnifyingglass") }
            NavigationStack { SettingsView() }
                .tabItem { Label(L.t("nav_settings"), systemImage: "gearshape.fill") }
        }
    }
}

/// Screens a tab can push.
enum Route: Hashable {
    case details(String)
    case library(Library)
}

extension View {
    func withRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .details(let id): DetailsView(itemId: id)
            case .library(let library): LibraryView(library: library)
            }
        }
    }
}
