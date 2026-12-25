import SwiftUI
import WebKit
import XCTest
@testable import LisekMovie

/// Draws the main screens with answers of a stub server. With the environment variable
/// SCREENS (a folder) their pictures are kept, to be looked at.
@MainActor
final class ScreenTests: XCTestCase {
    private static let long = (1...80).map { "<p>Akapit \($0). Zażółć gęślą jaźń, a lisek czyta dalej przy małej lampce.</p>" }.joined()
    private static let chapter = """
    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>1</title></head><body><h1>Rozdział pierwszy</h1>
    <script>document.body.id = 'ran'</script>\(long)</body></html>
    """

    private static func tracks(_ count: Int) -> String {
        "[" + (1...count).map { #"{"id":"t\#($0)","title":"Utwór \#($0)","artist":"Lisek i Przyjaciele","album":"Leśne nuty","album_id":"a","track_number":\#($0),"duration_seconds":\#(180 + $0),"native":true,"liked":\#($0 == 2)}"# }.joined(separator: ",") + "]"
    }

    private static func answer(_ path: String) -> (Int, String) {
        let ebook = #"{"id":"e","title":"Lis w bibliotece","author":"Anna Leśna","year":2024,"fraction":0.4,"description":"Opowieść o lisie, który nauczył się czytać."}"#
        let audiobook = #"{"id":"b","title":"Noc w lesie","author":"Anna Leśna","narrator":"Jan Sowa","duration_seconds":7200,"position_seconds":1800}"#
        let albums = "[" + (1...5).map { #"{"id":"a\#($0)","title":"Leśne nuty \#($0)","artist":"Lisek i Przyjaciele","year":202\#($0)}"# }.joined(separator: ",") + "]"
        switch path.split(separator: "?").first.map(String.init) ?? path {
        case "/api/libraries":
            return (200, #"[{"id":"f","name":"Filmy","library_type":"movies","subtitle":"TV","subtitle_in_nav":true},{"id":"m","name":"Muzyka","library_type":"music"},{"id":"b","name":"Audiobooki","library_type":"audiobooks"},{"id":"e","name":"Książki","library_type":"ebooks"}]"#)
        case "/api/tv/channels":
            return (200, #"[{"id":"1","name":"Lisek TV","number":"1","group_title":"Nasze","now":{"title":"Film na wieczór","starts_at":"2020-01-01T18:00:00Z","ends_at":"2040-01-01T20:00:00Z"},"next":{"title":"Dobranocka","starts_at":"2040-01-01T20:00:00Z","ends_at":"2040-01-01T21:00:00Z"}},{"id":"2","name":"Las 24","number":"2","group_title":"Natura"}]"#)
        case "/api/music/m/albums": return (200, albums)
        case "/api/music/m/genres": return (200, #"[{"name":"Folk","album_count":3},{"name":"Jazz","album_count":2}]"#)
        case "/api/music/albums/a": return (200, #"{"album":{"id":"a","title":"Leśne nuty","artist":"Lisek i Przyjaciele","year":2024},"tracks":\#(tracks(9))}"#)
        case "/api/audiobooks/b/books", "/api/audiobooks/continue": return (200, "[\(audiobook)]")
        case "/api/audiobooks/books/b":
            return (200, #"{"book":\#(audiobook),"files":[{"id":"f1","offset_seconds":0,"duration_seconds":7200,"native":true}],"chapters":[{"title":"Początek","start_seconds":0},{"title":"Zmierzch","start_seconds":1500},{"title":"Świt","start_seconds":5000}],"bookmarks":[]}"#)
        case "/api/ebooks/e/books", "/api/ebooks/continue": return (200, "[\(ebook)]")
        case "/api/ebooks/books/e":
            return (200, #"{"book":\#(ebook),"files":[{"id":"x","format":"epub","reader":"epub","file_size":1200000},{"id":"y","format":"mobi","reader":"download","file_size":900000}],"progress":{"file_id":"x","locator":"epubcfi(/6/4!/4)","fraction":0.4},"annotations":[]}"#)
        case "/api/media/film":
            return (200, #"{"id":"film","item_type":"movie","title":"Lis i noc","year":2024,"overview":"Lisek wyrusza nocą przez las, żeby odnaleźć zgubioną gwiazdę."}"#)
        case "/api/media/film/details":
            return (200, #"{"genres":["Przygodowy"],"runtime_minutes":96,"rating":7.8,"video":{"label":"1080p H.264"}}"#)
        case "/api/media/film/state": return (200, #"{"watched":false,"favorite":true}"#)
        case "/api/media/lost":
            return (200, #"{"id":"lost","item_type":"movie","title":"Zgubiony film","year":2021}"#)
        case "/api/media/lost/state": return (200, #"{"watched":false,"favorite":false}"#)
        case "/api/client/hello": return (200, #"{"product":"lisek-server","features":["file_status","syncplay"]}"#)
        case "/api/media/lost/file-status": return (200, #"{"state":"missing","missing_since":"2026-12-21T09:00:00Z"}"#)
        case "/api/media/film/file-status":
            return (200, #"{"state":null,"reuploaded_at":"2026-12-21T09:00:00Z","reupload_change":{"before":{"height":720,"size":1500000000,"video_codec":"h264","duration":5400},"after":{"height":1080,"size":4200000000,"video_codec":"hevc","duration":5400.4}}}"#)
        case "/api/media/file-flags":
            return (200, #"{"reuploaded":[{"id":"film","series_item_id":null}],"missing":["lost"]}"#)
        case "/api/libraries/films/items":
            return (200, #"{"items":[{"id":"film","item_type":"movie","title":"Lis i noc"},{"id":"lost","item_type":"movie","title":"Zgubiony film"},{"id":"x","item_type":"movie","title":"Zwykły film"}],"total":3}"#)
        case "/api/syncplay/rooms": return (201, #"{"code":"LSK234"}"#)
        case "/api/syncplay/rooms/LSK234": return (200, #"{"code":"LSK234","item_id":"film","title":"Lis i noc","playing":false,"position":0,"members":[]}"#)
        case "/api/me/access": return (200, #"{"can_download":true}"#)
        case "/api/media/film/download-ticket":
            return (200, #"{"url":"/x","file_name":"Lis_i_noc_(2024).mkv","size_bytes":1000}"#)
        default: return (404, "")
        }
    }

    private func model() -> AppModel {
        let app = AppModel(api: StubServer.client(files: ["/api/ebooks/files/x/content": EpubTests.book(nav: true, Self.chapter)], type: "application/epub+zip") { Self.answer($0.path) })
        app.setLanguage("pl", remember: false)
        return app
    }

    private func show<V: View>(_ view: V, _ app: AppModel) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view.environmentObject(app).preferredColorScheme(.dark).tint(Theme.gold))
        window.makeKeyAndVisible()
        return window
    }

    private func draw<V: View>(_ name: String, _ view: V, _ app: AppModel, seconds: Double = 1.5, until ready: () -> Bool = { true }) async throws {
        let window = try show(view, app)
        // GitHub's Macs are at times many times slower than others.
        for _ in 0..<600 where !ready() { try await Task.sleep(nanoseconds: 100_000_000) }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        // The system leaves web pages out of such pictures: theirs is kept next to it.
        let page = Self.webView(in: window)
        var text = ""
        // The first web page of a run may take the simulator many seconds.
        for _ in 0..<80 where page != nil && !text.contains("Akapit 3.") {
            text = try await page?.evaluateJavaScript("document.body ? document.body.innerText : ''") as? String ?? ""
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        let inside = try await page?.takeSnapshot(configuration: nil)
        window.isHidden = true
        if page != nil { XCTAssertTrue(text.contains("Akapit 3."), "\(name): \(text)") }
        XCTAssertGreaterThan(picture.size.width, 100, name)
        guard let folder = ProcessInfo.processInfo.environment["SCREENS"], !folder.isEmpty else { return }
        let place = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try XCTUnwrap(picture.jpegData(compressionQuality: 0.6)).write(to: place.appendingPathComponent(name + ".jpg"))
        try inside?.jpegData(compressionQuality: 0.5)?.write(to: place.appendingPathComponent(name + "-page.jpg"))
    }

    private static func webView(in view: UIView) -> WKWebView? {
        view as? WKWebView ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
    }

    private func library(_ id: String, _ name: String, _ type: String) throws -> Library {
        try ApiClient.decoder.decode(Library.self, from: Data(#"{"id":"\#(id)","name":"\#(name)","library_type":"\#(type)"}"#.utf8))
    }

    func testLibrarySubtitle() throws {
        func library(_ fields: String) throws -> Library {
            try ApiClient.decoder.decode(Library.self, from: Data(#"{"id":"a","name":"Seriale"\#(fields)}"#.utf8))
        }
        let shown = try library(#","subtitle":" TV ","subtitle_in_nav":true"#)
        XCTAssertEqual(shown.subtitleText, "TV")
        XCTAssertEqual(shown.navSubtitle, "TV")
        let hidden = try library(#","subtitle":"TV","subtitle_in_nav":false"#)
        XCTAssertEqual(hidden.subtitleText, "TV")
        XCTAssertNil(hidden.navSubtitle)
        for fields in ["", #","subtitle":null"#, #","subtitle":"  ""#] { XCTAssertNil(try library(fields).subtitleText) }
    }

    func testLibrariesAndTelevision() async throws {
        let app = model()
        try await draw("1-libraries", NavigationStack { LibrariesView().withRoutes() }, app)
        try await draw("2-live", NavigationStack { LiveTvView().withRoutes() }, app)
        let live = LivePlayback(app.api, try await app.api.liveChannels(), 0)
        live.tune()
        try await draw("3-live-player", PlayerControls(controller: live, previews: TrickplayImages(api: app.api), close: {}, fill: { _ in }).background(Color.black), app)
        live.close()
    }

    func testFilmPage() async throws {
        let app = model()
        try await draw("b-film", NavigationStack { DetailsView(itemId: "film").withRoutes() }, app) {
            Downloads.shared.closedFormat("film") != nil
        }
        XCTAssertEqual(Downloads.shared.closedFormat("film"), "MKV")
        try await draw("c-film-missing", NavigationStack { DetailsView(itemId: "lost").withRoutes() }, app, seconds: 2)
        XCTAssertEqual(app.fileMarks.of("lost"), .missing)
        let films = try library("films", "Filmy", "movies")
        try await draw("d-marks", NavigationStack { LibraryView(library: films).withRoutes() }.environment(\.fileMarks, app.fileMarks), app)
    }

    func testWatchingTogether() async throws {
        let app = model()
        try await draw("e-share-room", ShareRoomView(itemId: "film"), app)
        try await draw("f-join-room", JoinRoomView(), app)
    }

    func testMusicAndAudiobooks() async throws {
        let app = model()
        let music = try library("m", "Muzyka", "music")
        let books = try library("b", "Audiobooki", "audiobooks")
        try await draw("4-music", NavigationStack { MusicLibraryView(library: music).withRoutes() }, app)
        try await draw("5-album", NavigationStack { AlbumView(id: "a").withRoutes() }, app)
        try await draw("6-audiobooks", NavigationStack { AudiobooksView(library: books).withRoutes() }, app)
        try await draw("7-audiobook", NavigationStack { AudiobookView(id: "b").withRoutes() }, app)
    }

    func testBooks() async throws {
        let app = model()
        let ebooks = try library("e", "Książki", "ebooks")
        try await draw("8-ebooks", NavigationStack { EbooksView(library: ebooks).withRoutes() }, app)
        try await draw("9-ebook", NavigationStack { EbookView(id: "e").withRoutes() }, app)
        let detail = try await app.api.ebook("e")
        let file = try XCTUnwrap(detail.preferredFile)
        try await draw("a-reader", ReaderView(reading: Reading(detail: detail, file: file)), app, seconds: 4)
    }

    /// A book opens where it was left, in the reader's colours, and its scripts do not run.
    func testTheReaderPage() async throws {
        let app = model()
        let html = Data(Self.chapter.utf8)
        let view = BookWebView(
            source: .init(path: "a/1.xhtml", read: { $0 == "a/1.xhtml" ? html : nil }),
            css: ReaderTheme.css(.sepia, 120), start: 0.5, anchor: nil, moved: { _ in }, follow: { _, _ in }
        )
        let window = try show(view, app)
        defer { window.isHidden = true }
        var place = 0.0
        // The first web page of a run may take the simulator many seconds.
        for _ in 0..<600 where place < 0.4 {
            try await Task.sleep(nanoseconds: 100_000_000)
            guard let scroll = Self.webView(in: window)?.scrollView else { continue }
            let length = scroll.contentSize.height - scroll.bounds.height
            place = length > 100 ? scroll.contentOffset.y / length : 0
        }
        XCTAssertEqual(place, 0.5, accuracy: 0.05)
        let web = try XCTUnwrap(Self.webView(in: window))
        let ran = try await web.evaluateJavaScript("document.body.id") as? String
        XCTAssertEqual(ran, "", "a book's script must not run")
        let color = try await web.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String
        XCTAssertEqual(color, "rgb(244, 236, 216)")
    }
}
