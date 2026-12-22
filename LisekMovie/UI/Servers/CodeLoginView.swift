import CoreImage.CIFilterBuiltins
import SwiftUI

/// Signing in with a code that is approved on another device: the address, the code
/// and a QR code of the link. Asks the server for the answer while it is on the screen.
struct CodeLoginView: View {
    @EnvironmentObject private var app: AppModel
    let server: ServerEntry
    let base: URL
    let start: DeviceCodeStart
    /// The code was approved; nil with the reason when it was not.
    let onEnd: (LoginResponse?, UserMessage?) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(L.t("code_hint"))
                    .foregroundColor(Theme.textBody)
                    .multilineTextAlignment(.center)
                Text(Self.link(base, code: nil))
                    .font(.body.weight(.semibold))
                    .foregroundColor(Theme.textPrimary)
                    .textSelection(.enabled)
                Text(start.userCode)
                    .font(.system(size: 38, weight: .bold, design: .monospaced))
                    .foregroundColor(Theme.gold)
                    .textSelection(.enabled)
                    .accessibilityLabel(start.userCode.map(String.init).joined(separator: " "))
                if let picture = QRCode.image(Self.link(base, code: start.userCode)) {
                    Image(uiImage: picture)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                        .frame(width: 210, height: 210)
                        .accessibilityHidden(true)
                    Text(L.t("code_scan_hint")).font(.footnote).foregroundColor(Theme.textMuted)
                }
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.gold)
                    Text(L.t("code_waiting")).font(.footnote).foregroundColor(Theme.textMuted)
                }
                Button(L.t("cancel")) { onEnd(nil, nil) }.buttonStyle(SoftButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .screen()
        .navigationTitle(L.t("sign_in_with_code"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await wait() }
    }

    private func wait() async {
        var pace = PollPace(interval: start.interval)
        while true {
            do { try await Task.sleep(nanoseconds: pace.nanoseconds) } catch { return }
            do {
                let poll = try await app.api.pollDeviceCode(base, start.deviceCode)
                if Task.isCancelled { return }
                switch poll {
                case .pending: break
                case .slowDown: pace.slowDown()
                case .denied: return onEnd(nil, UserMessage(L.t("code_denied")))
                case .expired: return onEnd(nil, UserMessage(L.t("code_expired")))
                case .approved(let response): return onEnd(response, nil)
                }
            } catch {
                if Task.isCancelled { return }
                let failure = error as? ApiError ?? .unreachable(error)
                // A dropped connection: keep waiting, the code is still valid.
                if failure.status == 0 { continue }
                return onEnd(nil, AppModel.loginProblem(failure))
            }
        }
    }

    /// The approval page on the address this app uses for the server. The server's own
    /// link is built from the request's Host header, which may be out of the other
    /// device's reach.
    static func link(_ base: URL, code: String?) -> String {
        let page = ApiClient.join(base, "link")?.absoluteString ?? ""
        guard let code else { return page }
        return page + "?code=" + (code.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-"))) ?? code)
    }
}

/// Seconds between polls: what the server asks for, 5 more after each "slow down".
struct PollPace: Equatable {
    private(set) var seconds: Int

    init(interval: Int?) { seconds = min(max(interval ?? 5, 1), 60) }

    var nanoseconds: UInt64 { UInt64(seconds) * 1_000_000_000 }

    mutating func slowDown() { seconds = min(seconds + 5, 60) }
}

enum QRCode {
    /// One point for each module; shown enlarged without smoothing.
    static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let picture = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: picture)
    }
}
