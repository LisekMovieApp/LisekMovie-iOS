import Foundation

/// Subtitles of a film: a stream inside the file, or a file next to it.
struct SubtitleTrack: Decodable, Identifiable, Equatable {
    /// `s<index>` in the file, `x<n>` a file next to it: what a playback start takes.
    var id: String
    var language: String?
    var title: String?
    /// `text`, or `image` (the server burns those into the picture).
    var kind: String?
    var forced: Bool?
    var isDefault: Bool?
    /// A file next to the video.
    var external: Bool?
    /// WebVTT of a file next to the video, when the video is played as it is.
    var url: String?
    /// Its place among the subtitles of the HLS stream.
    var hlsRendition: Int?

    var isImage: Bool { kind == "image" }
    var isForced: Bool { forced == true }
}

struct AudioTrack: Decodable, Identifiable, Equatable {
    var index: Int
    var codec: String?
    var language: String?
    var title: String?
    var channels: Int?
    var isDefault: Bool?

    var id: Int { index }

    /// "Polski · Lektor · AC3 5.1".
    func label(in app: String) -> String {
        let name = TrackLanguage.name(language, in: app)
        var own = (title ?? "").trimmingCharacters(in: .whitespaces)
        if own.caseInsensitiveCompare(name ?? "") == .orderedSame || own.lowercased() == language?.lowercased() { own = "" }
        let layout = channels.map { [1: "1.0", 2: "2.0", 6: "5.1", 8: "7.1"][$0] ?? "\($0) ch" }
        let format = [codec?.uppercased(), layout].compactMap { $0 }.joined(separator: " ")
        let parts = [name, own, format].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "#\(index)" : parts.joined(separator: " · ")
    }
}

/// Languages of tracks: files say `pol`, the player `pl` or `pl-PL`.
enum TrackLanguage {
    private static let short = [
        "pol": "pl", "eng": "en", "ger": "de", "deu": "de", "fre": "fr", "fra": "fr", "spa": "es", "ita": "it", "rus": "ru",
        "ukr": "uk", "cze": "cs", "ces": "cs", "slo": "sk", "slk": "sk", "jpn": "ja", "kor": "ko", "chi": "zh", "zho": "zh",
        "por": "pt", "dut": "nl", "nld": "nl", "swe": "sv", "nor": "no", "nob": "nb", "dan": "da", "fin": "fi", "hun": "hu",
        "rum": "ro", "ron": "ro", "bul": "bg", "hrv": "hr", "srp": "sr", "gre": "el", "ell": "el", "tur": "tr", "ara": "ar",
        "heb": "he", "hin": "hi", "lit": "lt", "lav": "lv", "est": "et", "vie": "vi", "tha": "th", "ind": "id",
    ]

    /// `pl` for `pol`, `pl` and `pl-PL`; nil when unknown.
    static func code(_ tag: String?) -> String? {
        guard let first = tag?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first else { return nil }
        let base = String(first)
        guard !["und", "mul", "zxx", "mis"].contains(base) else { return nil }
        return short[base] ?? base
    }

    static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a = code(a), let b = code(b) else { return false }
        return a == b
    }

    /// "polski", in the app's language.
    static func name(_ tag: String?, in language: String) -> String? {
        guard let code = code(tag) else { return nil }
        let name = Locale(identifier: language).localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

extension SubtitleTrack {
    private static let forcedWord = try? NSRegularExpression(pattern: "[(\\[]?forced[)\\]]?", options: .caseInsensitive)

    /// "Polski · Komentarz · wymuszone".
    func label(in language: String, forcedWord word: String) -> String {
        var own = title ?? ""
        // A title such as "pol (forced)" only repeats what the language and the mark say.
        if isForced, let regex = Self.forcedWord {
            own = regex.stringByReplacingMatches(in: own, range: NSRange(own.startIndex..., in: own), withTemplate: "")
        }
        own = own.trimmingCharacters(in: .whitespaces)
        let name = TrackLanguage.name(self.language, in: language)
        if own.caseInsensitiveCompare(name ?? "") == .orderedSame || own.lowercased() == self.language?.lowercased() { own = "" }
        let parts = [name, own.isEmpty ? nil : own, isForced ? word : nil].compactMap { $0 }
        return parts.isEmpty || (name == nil && own.isEmpty) ? ([id] + parts).joined(separator: " · ") : parts.joined(separator: " · ")
    }

    /// What to show when the viewer picked nothing for this video. `language`: subtitles they
    /// picked before; nil: none, and then only forced ones (signs and foreign dialogue) in the
    /// app's own language. Pictures are never picked by themselves: they cost the server a
    /// conversion.
    static func automatic(_ tracks: [SubtitleTrack], language: String?, app: String) -> SubtitleTrack? {
        let texts = tracks.filter { !$0.isImage }
        func pick(_ language: String, forced: Bool) -> SubtitleTrack? {
            let found = texts.filter { $0.isForced == forced && TrackLanguage.same($0.language, language) }
            return found.first { $0.isDefault == true } ?? found.first
        }
        if let language, let full = pick(language, forced: false) ?? pick(language, forced: true) { return full }
        return pick(app, forced: true)
    }
}

/// What the player says about one of its own subtitle choices.
struct SubtitleOption: Equatable {
    var language: String?
    var forced: Bool

    /// Which of the player's `options` is `track`, one of the `tracks` in the stream. By language
    /// first: the player may leave some out or order them its own way.
    static func index(of track: SubtitleTrack, in tracks: [SubtitleTrack], _ options: [SubtitleOption]) -> Int? {
        func twin(_ t: SubtitleTrack) -> Bool { t.isForced == track.isForced && TrackLanguage.code(t.language) == TrackLanguage.code(track.language) }
        let twins = tracks.filter(twin)
        let same = options.indices.filter {
            options[$0].forced == track.isForced && TrackLanguage.code(options[$0].language) == TrackLanguage.code(track.language)
        }
        if let place = twins.firstIndex(of: track), same.count == twins.count { return same[place] }
        // The player names no languages: the order is all there is.
        if same.isEmpty, options.count == tracks.count, let place = tracks.firstIndex(of: track), options[place].language == nil { return place }
        return nil
    }
}

/// One line of WebVTT subtitles.
struct Cue: Equatable {
    var start: Double
    var end: Double
    var text: String

    /// The cues of a WebVTT file, in order. What cannot be read is left out.
    static func parse(_ vtt: String) -> [Cue] {
        let text = vtt.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var cues: [Cue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let at = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[at].components(separatedBy: "-->")
            guard times.count == 2, let start = seconds(times[0]), let end = seconds(times[1]), end > start else { continue }
            let words = plain(lines[(at + 1)...].joined(separator: "\n"))
            if !words.isEmpty { cues.append(Cue(start: start, end: end, text: words)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// `01:02:03.456` or `02:03.456`, with cue settings after it.
    private static func seconds(_ text: String) -> Double? {
        guard let stamp = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { return nil }
        var total = 0.0
        for part in stamp.replacingOccurrences(of: ",", with: ".").split(separator: ":") {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// Without the marks: `<i>`, `<c.yellow>`, `{\an8}`.
    private static func plain(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "<[^>\n]*>", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\{\\\\[^}\n]*\\}", with: "", options: .regularExpression)
        for (mark, sign) in [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&lrm;", ""), ("&rlm;", ""), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: mark, with: sign)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text shown at `time`; lines that overlap go under each other.
    static func text(_ cues: [Cue], at time: Double) -> String? {
        let shown = cues.prefix { $0.start <= time }.suffix(40).filter { time < $0.end }.map(\.text)
        return shown.isEmpty ? nil : shown.joined(separator: "\n")
    }
}
