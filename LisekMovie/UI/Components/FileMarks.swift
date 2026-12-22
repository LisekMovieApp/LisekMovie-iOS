import SwiftUI

private struct FileMarksKey: EnvironmentKey { static let defaultValue = FileMarks() }

extension EnvironmentValues {
    /// Which titles are missing from the server's disk or were replaced lately.
    var fileMarks: FileMarks {
        get { self[FileMarksKey.self] }
        set { self[FileMarksKey.self] = newValue }
    }
}

/// "Unavailable" or "Re-uploaded" on a card.
struct FileChip: View {
    let mark: FileMark

    var body: some View {
        let color = mark == .missing ? Theme.warning : Theme.success
        Text(L.t(mark == .missing ? "file_missing" : "file_reuploaded"))
            .font(.caption2.weight(.bold))
            .foregroundColor(color)
            .lineLimit(1)
            // "Zreuploadowano" is a little wider than a poster of the grid.
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.6)))
    }
}

/// The marks in the corner of a card: what is new, and what happened to the file.
struct CardMarks: View {
    @Environment(\.fileMarks) private var marks
    let itemId: String?
    var badge: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let text = badgeText(badge) {
                Text(text)
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Theme.gold)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            if let mark = itemId.flatMap(marks.of) { FileChip(mark: mark) }
        }
        .padding(6)
    }
}

/// Why the film cannot be played, or what changed in its new file (web `FileStatusBar`).
struct FileNote: View {
    let mark: FileMark
    let status: FileStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FileChip(mark: mark)
            ForEach(Self.lines(mark, status), id: \.self) { line in
                Text(line).font(.footnote).foregroundColor(Theme.textBody)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The day the file was replaced, then "Resolution: 720p → 1080p" for each fact that changed.
    static func lines(_ mark: FileMark, _ status: FileStatus?) -> [String] {
        guard mark == .reuploaded else { return [L.t("file_missing_note")] }
        let day = status?.reuploadDay.map { day -> String in
            let format = DateFormatter()
            format.locale = Locale(identifier: L.language)
            format.dateStyle = .medium
            return format.string(from: day)
        }
        let changes = (status?.reuploadChange?.differences ?? []).map { change -> String in
            switch change {
            case .height(let a, let b): return L.t("file_resolution") + ": \(a)p → \(b)p"
            case .size(let a, let b): return L.t("file_size") + ": " + Download.sizeText(a) + " → " + Download.sizeText(b)
            case .codec(let a, let b): return L.t("file_codec") + ": \(a) → \(b)"
            case .length(let a, let b): return L.t("file_length") + ": " + clock(a) + " → " + clock(b)
            }
        }
        return [day].compactMap { $0 } + changes
    }
}
