import PhotosUI
import SwiftUI
import UIKit

/// "Report a problem": a description, a category, the app log and a picture, sent to
/// the server (`POST /api/reports`). Settings links here only when the server has the
/// `bug_reports` feature.
struct ReportView: View {
    @EnvironmentObject private var app: AppModel

    @State private var description = ""
    @State private var category = "other"
    @State private var attachLog = true
    @State private var photo: PhotosPickerItem?
    @State private var picture: Data?
    @State private var busy = false
    @State private var error: String?
    @State private var sent = false

    var body: some View {
        Form {
            Section {
                Text(L.t("report_intro")).foregroundColor(Theme.textMuted)
            }
            .listRowBackground(Theme.surface)

            Section(L.t("report_category")) {
                Picker(L.t("report_category"), selection: $category) {
                    ForEach(BugReports.categories, id: \.self) { code in
                        Text(L.t("report_cat_\(code)")).tag(code)
                    }
                }
                .labelsHidden()
            }
            .listRowBackground(Theme.surface)

            Section(L.t("report_description")) {
                ZStack(alignment: .topLeading) {
                    if description.isEmpty {
                        Text(L.t("report_placeholder"))
                            .foregroundColor(Theme.textSubtle)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                    }
                    TextEditor(text: $description)
                        .frame(minHeight: 140)
                        .scrollContentBackground(.hidden)
                        .foregroundColor(Theme.textPrimary)
                }
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle(L.t("report_attach_log"), isOn: $attachLog).tint(Theme.gold)
                PhotosPicker(selection: $photo, matching: .images) {
                    Text(L.t(picture == nil ? "report_add_picture" : "report_change_picture"))
                }
                if let picture {
                    HStack {
                        Text(L.f("report_picture_added", picture.count / 1024)).foregroundColor(Theme.textBody)
                        Spacer()
                        Button(L.t("report_remove_picture"), role: .destructive) {
                            self.picture = nil
                            photo = nil
                        }
                    }
                }
            } footer: {
                Text(L.t("report_privacy"))
            }
            .listRowBackground(Theme.surface)

            Section {
                if let error {
                    Text(error).foregroundColor(Theme.error)
                }
                if sent {
                    Text(L.t("report_thanks")).foregroundColor(Theme.success)
                }
                Button {
                    Task { await send() }
                } label: {
                    HStack {
                        Text(L.t(busy ? "report_sending" : "report_send"))
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .screen()
        .navigationTitle(L.t("report_title"))
        .onChange(of: photo) { item in
            guard let item else { return }
            Task { await load(item) }
        }
    }

    /// The picked photo as a JPEG at most 1920 px on its longer side.
    private func load(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            error = L.t("report_picture_invalid")
            return
        }
        let side = max(image.size.width, image.size.height)
        let scale = min(1, 1920 / max(side, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = scaled.jpegData(compressionQuality: 0.85), jpeg.count <= BugReports.maxPictureBytes else {
            error = L.t("report_picture_too_large")
            return
        }
        picture = jpeg
        error = nil
    }

    private func send() async {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        guard !text.isEmpty else { error = L.t("report_empty"); return }
        guard text.count <= BugReports.maxDescription else { error = L.t("report_too_long"); return }
        busy = true
        error = nil
        sent = false
        defer { busy = false }
        let device = UIDevice.current
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        var log = ""
        if attachLog {
            log = BugReports.redact(await BugReports.appLog())
        }
        let report = BugReportRequest(
            description: text,
            category: category,
            appVersion: version,
            platform: device.userInterfaceIdiom == .pad ? "ipados" : "ios",
            osVersion: "\(device.systemName) \(device.systemVersion)",
            device: device.model,
            language: L.language,
            screen: "settings",
            log: log.isEmpty ? nil : log
        )
        do {
            _ = try await app.api.sendBugReport(report, picture: picture)
            description = ""
            category = "other"
            picture = nil
            photo = nil
            sent = true
        } catch let e as ApiError {
            switch e.status {
            case 429: error = L.t("report_rate_limited")
            case 0: error = L.t("report_unreachable")
            case 413: error = L.t("report_picture_too_large")
            default: error = L.t("report_failed")
            }
        } catch {
            self.error = L.t("report_failed")
        }
    }
}
