import Foundation

/// Seek-bar previews (`GET /api/media/{id}/trickplay`): thumbnail n shows the moment
/// n × `intervalSeconds`; it is on sheet n / (columns × rows), in reading order.
struct TrickplayManifest: Decodable {
    var intervalSeconds: Int?
    var width: Int?
    var height: Int?
    var columns: Int?
    var rows: Int?
    var count: Int?
    var sheets: [String]?

    struct Tile: Equatable {
        var sheet: Int
        var x: Int
        var y: Int
        var width: Int
        var height: Int
    }

    /// Where the thumbnail for `seconds` is; nil when there is none.
    func tile(at seconds: Double) -> Tile? {
        guard seconds.isFinite, seconds >= 0,
              let interval = intervalSeconds, let columns, let rows, let count, let width, let height,
              interval > 0, columns > 0, rows > 0, count > 0, width > 0, height > 0 else { return nil }
        let index = Int(min(Double(count - 1), seconds / Double(interval)))
        let perSheet = columns * rows
        let sheet = index / perSheet
        guard sheet < (sheets?.count ?? 0) else { return nil }
        let cell = index % perSheet
        return Tile(sheet: sheet, x: cell % columns * width, y: cell / columns * height, width: width, height: height)
    }
}
