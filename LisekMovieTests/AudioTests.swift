import XCTest
@testable import LisekMovie

final class AudioTests: XCTestCase {
    private func tracks(_ ids: String) -> [Track] { ids.map { Track(id: String($0), title: String($0)) } }

    private func queue(_ ids: String, at: Int = 0, shuffled: Bool = false) -> TrackQueue {
        var q = TrackQueue()
        q.replace(tracks(ids), at: at, shuffled: shuffled)
        return q
    }

    private func rest(_ q: inout TrackQueue) -> String {
        var out = ""
        while out.count < 20, q.advance(finished: true) { out += q.current?.id ?? "" }
        return out
    }

    func testInOrder() {
        var q = queue("abc")
        XCTAssertFalse(q.back())
        XCTAssertEqual(rest(&q), "bc")
        XCTAssertEqual(q.current?.id, "c", "stays on the last one")
        XCTAssertTrue(q.back())
        XCTAssertEqual(q.current?.id, "b")
    }

    func testRepeats() {
        var q = queue("ab")
        q.repeating = .one
        XCTAssertTrue(q.advance(finished: true))
        XCTAssertEqual(q.current?.id, "a")
        XCTAssertTrue(q.advance(finished: false), "the next button goes on")
        XCTAssertEqual(q.current?.id, "b")
        q.repeating = .all
        XCTAssertTrue(q.advance(finished: true))
        XCTAssertEqual(q.current?.id, "a")
    }

    func testShuffledPlaysEachOnceAndGoesBack() {
        var q = queue("abcdef", at: 2, shuffled: true)
        XCTAssertEqual(q.current?.id, "c")
        let order = rest(&q)
        XCTAssertEqual(String(order.sorted()), "abdef")
        XCTAssertTrue(q.back())
        XCTAssertEqual(q.current?.id, String(order.dropLast().last!))
        XCTAssertTrue(q.advance(finished: false))
        XCTAssertEqual(q.current?.id, String(order.last!), "forward again to the same one")
    }

    func testChangingTheQueue() {
        for shuffled in [false, true] {
            var q = queue("abc", shuffled: shuffled)
            q.insertNext(tracks("x"))
            q.append(tracks("z"))
            XCTAssertTrue(q.advance(finished: true))
            if !shuffled { XCTAssertEqual(q.current?.id, "x") }
        }
        var q = queue("abc", at: 1)
        XCTAssertFalse(q.remove(at: 0))
        XCTAssertEqual(q.current?.id, "b")
        XCTAssertTrue(q.remove(at: 0))
        XCTAssertEqual(q.current?.id, "c")
        XCTAssertTrue(q.remove(at: 0))
        XCTAssertNil(q.current)
        XCTAssertFalse(q.advance(finished: false))
        XCTAssertFalse(q.remove(at: 5))
    }

    func testLyrics() {
        let timed = Lyrics(kind: "lrc", text: "[ar:Ola]\n[00:12.50]Dwa\n[00:01.00][01:02.5]Raz\r\n[00:20]")
        XCTAssertEqual(timed.lines, [
            .init(at: 1, text: "Raz"), .init(at: 12.5, text: "Dwa"), .init(at: 20, text: ""), .init(at: 62.5, text: "Raz"),
        ])
        XCTAssertEqual(Lyrics(kind: "plain", text: "[Refren]\nLa").lines.map(\.text), ["[Refren]", "La"])
    }

    private let book = AudiobookDetail(
        book: Audiobook(id: "b", durationSeconds: 300),
        files: [AudiobookFile(id: "1", offsetSeconds: 0, durationSeconds: 100), AudiobookFile(id: "2", offsetSeconds: 100, durationSeconds: 200)],
        chapters: [BookChapter(title: "I", startSeconds: 0), BookChapter(title: "II", startSeconds: 150)]
    )

    func testPlacesInABook() {
        XCTAssertEqual(book.locate(100)?.file, 1)
        XCTAssertEqual(book.locate(100)?.inside, 0)
        XCTAssertEqual(book.locate(99)?.inside, 99)
        XCTAssertEqual(book.locate(999)?.inside, 200)
        XCTAssertNil(AudiobookDetail(book: Audiobook(id: "x")).locate(5))
        XCTAssertEqual(book.chapter(at: 149.8), 1)
        XCTAssertEqual(book.chapterEnd(at: 10), 150)
        XCTAssertEqual(book.chapterEnd(at: 200), 300)
        XCTAssertEqual(book.previousChapter(from: 160), 150)
        XCTAssertEqual(book.previousChapter(from: 151), 0)
    }

    func testWhereABookGoesOn() {
        var b = book
        b.book.positionSeconds = 120
        XCTAssertEqual(b.resumeAt, 120)
        b.book.positionSeconds = 297
        XCTAssertEqual(b.resumeAt, 0)
        b.book.positionSeconds = 120
        b.book.finished = true
        XCTAssertEqual(b.resumeAt, 0)
    }

    func testSpeeds() {
        XCTAssertEqual([1, 1.25, 1.5, 1.1].map(BookSpeed.label), ["1×", "1.25×", "1.5×", "1.1×"])
    }
}
