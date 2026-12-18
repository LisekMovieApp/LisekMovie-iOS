import SwiftUI

/// Poster with the title under it (web panel card).
struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = Theme.posterWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(path: item.posterUrl)
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(alignment: .topLeading) {
                    if let badge = badgeText(item.badge) {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Theme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .padding(6)
                    }
                }
            Text(item.displayTitle)
                .font(.footnote.weight(.medium))
                .foregroundColor(Theme.textBody)
                .lineLimit(1)
            if let year = item.year {
                Text(String(year))
                    .font(.caption2)
                    .foregroundColor(Theme.textSubtle)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private func badgeText(_ badge: String?) -> String? {
    switch badge {
    case "new_series": return L.t("badge_new_series")
    case "new_season": return L.t("badge_new_season")
    case "new_episodes": return L.t("badge_new_episodes")
    case "new", "new_movie": return L.t("badge_new_movie")
    default: return nil
    }
}

/// Web-style 16:9 card with an optional caption and progress bar.
struct LandscapeCard: View {
    let imagePath: String?
    let title: String
    let caption: String
    let progress: Double?
    var badge: String? = nil
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var width: CGFloat { sizeClass == .regular ? 288 : 185 }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(path: imagePath).frame(width: width, height: width * 9 / 16).clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.medium)).lineLimit(1)
                if !caption.isEmpty {
                    Text(caption).font(.caption2).foregroundColor(Theme.textBody).lineLimit(1)
                }
            }
            .foregroundColor(Theme.textPrimary).padding(8)
            if let progress { ProgressLine(value: progress) }
        }
        .frame(width: width, height: width * 9 / 16)
        .overlay(alignment: .topLeading) {
            if let badge = badgeText(badge) {
                Text(badge).font(.caption2.bold()).foregroundColor(.black)
                    .padding(4).background(Theme.gold).cornerRadius(4).padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}

/// Thin gold progress bar on a dark track.
struct ProgressLine: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.25))
                Rectangle().fill(Theme.gold).frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: 3)
    }
}

/// A titled horizontal row.
struct MediaRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundColor(Theme.textPrimary)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { content() }
                    .padding(.horizontal, 16)
            }
        }
    }
}

/// Loading, error with retry, or empty. A failure for a passing reason
/// (network, restarting server) is tried again by itself every 10 s.
struct StateView: View {
    enum Kind { case loading, failed, empty }
    let kind: Kind
    var retry: (() -> Void)?
    /// Read once when the view appears: why the last request failed.
    @State private var failure = LastFailure.shared.error

    var body: some View {
        VStack(spacing: 14) {
            switch kind {
            case .loading:
                ProgressView().tint(Theme.gold)
                Text(L.t("loading")).foregroundColor(Theme.textMuted)
            case .failed:
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundColor(Theme.textMuted)
                Text(L.t("load_failed"))
                    .multilineTextAlignment(.center)
                    .foregroundColor(Theme.textBody)
                if let failure {
                    Text(failure.userMessage)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundColor(Theme.textMuted)
                }
                if let retry {
                    if failure?.isTemporary == true {
                        Text(L.t("auto_retry")).font(.footnote).foregroundColor(Theme.textMuted)
                    }
                    Button(L.t("retry"), action: retry).buttonStyle(SoftButtonStyle())
                }
            case .empty:
                Text(L.t("empty_library")).foregroundColor(Theme.textMuted)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: kind == .failed) {
            guard kind == .failed, let retry, failure?.isTemporary == true else { return }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { retry() }
        }
    }
}

/// The LisekMovie mark and wordmark.
struct Logo: View {
    var height: CGFloat = 56

    var body: some View {
        HStack(spacing: 10) {
            Image("LogoMark").resizable().scaledToFit().frame(height: height)
            Image("LogoText").resizable().scaledToFit().frame(height: height * 0.62)
        }
    }
}

extension View {
    /// Black screen background.
    func screen() -> some View {
        background(Theme.base.ignoresSafeArea())
    }
}

/// "S1:O2" for an episode.
func episodeLabel(season: Int?, episode: Int?) -> String? {
    guard let season, let episode else { return nil }
    return L.f("episode_short", season, episode)
}
