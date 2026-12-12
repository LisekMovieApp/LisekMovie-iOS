import UIKit

/// Builds the `ClientCapabilities` sent at playback start, so the server direct-plays
/// what AVPlayer can play (mp4/mov with H.264/HEVC) and remuxes or transcodes the
/// rest to HLS. AVPlayer does not play mkv or webm from a plain URL.
enum Capabilities {
    @MainActor
    static func detect() -> ClientCapabilities {
        let size = UIScreen.main.nativeBounds.size
        let width = Int(max(size.width, size.height))
        let height = Int(min(size.width, size.height))
        return ClientCapabilities(
            family: "unknown",
            containers: ["mp4", "mov"],
            // Every iPhone that runs iOS 16 (A11 and later) decodes HEVC Main10 in hardware.
            videoCodecs: ["h264", "hevc", "hevc_10bit"],
            audioCodecs: ["aac", "mp3", "ac3", "eac3", "flac", "alac"],
            maxAudioChannels: 2,
            hdrFormats: [],
            hls: "native",
            interlaced: false,
            maxWidth: max(width, 1920),
            maxHeight: max(height, 1080)
        )
    }
}
