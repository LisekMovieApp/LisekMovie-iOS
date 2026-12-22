import Foundation

enum RepeatMode: CaseIterable {
    case off, all, one
}

/// The music player's queue: what plays, what comes next, shuffled or repeated.
struct TrackQueue {
    /// `id` tells two plays of the same track apart.
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        var track: Track
    }

    private(set) var entries: [Entry] = []
    private(set) var index = 0
    var repeating = RepeatMode.off
    /// The order of a shuffled queue: ids still to come and those that have been played.
    private var upcoming: [UUID] = []
    private var played: [UUID] = []
    private(set) var shuffled = false

    var current: Track? { entries.indices.contains(index) ? entries[index].track : nil }
    var isEmpty: Bool { entries.isEmpty }

    mutating func replace(_ tracks: [Track], at start: Int, shuffled: Bool) {
        entries = tracks.map { Entry(track: $0) }
        index = entries.isEmpty ? 0 : min(max(start, 0), entries.count - 1)
        shuffle(shuffled)
    }

    mutating func shuffle(_ on: Bool) {
        shuffled = on
        played = []
        upcoming = on ? entries.enumerated().filter { $0.offset != index }.map(\.element.id).shuffled() : []
    }

    mutating func append(_ tracks: [Track]) {
        let new = tracks.map { Entry(track: $0) }
        entries += new
        if shuffled { upcoming = (upcoming + new.map(\.id)).shuffled() }
    }

    /// Right after the current track, also in a shuffled queue.
    mutating func insertNext(_ tracks: [Track]) {
        let new = tracks.map { Entry(track: $0) }
        entries.insert(contentsOf: new, at: entries.isEmpty ? 0 : index + 1)
        if shuffled { upcoming = new.map(\.id) + upcoming }
    }

    /// True when the current track was removed: `index` is then the one to play.
    mutating func remove(at n: Int) -> Bool {
        guard entries.indices.contains(n) else { return false }
        let id = entries.remove(at: n).id
        upcoming.removeAll { $0 == id }
        played.removeAll { $0 == id }
        let wasCurrent = n == index
        if n < index { index -= 1 }
        index = min(index, max(entries.count - 1, 0))
        if wasCurrent, shuffled, entries.indices.contains(index) { upcoming.removeAll { $0 == entries[index].id } }
        return wasCurrent
    }

    mutating func jump(to n: Int) {
        guard entries.indices.contains(n) else { return }
        if shuffled {
            if n != index { played.append(entries[index].id) }
            upcoming.removeAll { $0 == entries[n].id }
        }
        index = n
    }

    /// Moves to the next track. False at the end of the queue.
    /// `finished`: the track played to its end, so "repeat one" plays it again.
    mutating func advance(finished: Bool) -> Bool {
        guard !entries.isEmpty else { return false }
        if finished, repeating == .one { return true }
        if shuffled {
            if upcoming.isEmpty {
                guard repeating != .off else { return false }
                shuffle(true)
                if upcoming.isEmpty { return true }
            }
            guard let n = entries.firstIndex(where: { $0.id == upcoming[0] }) else { return false }
            jump(to: n)
            return true
        }
        if index + 1 < entries.count {
            index += 1
            return true
        }
        guard repeating != .off else { return false }
        index = 0
        return true
    }

    /// Moves to the track before. False when there is none.
    mutating func back() -> Bool {
        if shuffled {
            guard let last = played.popLast(), let n = entries.firstIndex(where: { $0.id == last }) else { return false }
            upcoming.insert(entries[index].id, at: 0)
            index = n
            return true
        }
        guard index > 0 else { return false }
        index -= 1
        return true
    }
}
