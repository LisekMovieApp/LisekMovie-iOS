import SwiftUI

/// What is asked to be watched together.
struct TogetherItem: Identifiable {
    let id: String
}

private func roomError(_ error: Error) -> String {
    let e = error as? ApiError
    switch e?.code {
    case "room_not_found"?: return L.t("together_not_found")
    case "too_many_rooms"?: return L.t("together_too_many")
    default: return e?.userMessage ?? L.t("error_generic")
    }
}

/// Opens a room for a film or an episode and shows how others get in. The room starts where
/// this account stopped watching.
struct ShareRoomView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let itemId: String

    private struct Opened {
        var code: String
        var title: String
        var position: Double
    }

    @State private var room: Opened?
    @State private var error: String?

    var body: some View {
        TogetherSheet {
            if let room {
                if !room.title.isEmpty { Text(room.title).font(.headline).foregroundColor(Theme.textBody) }
                Text(L.t("together_share")).foregroundColor(Theme.textPrimary)
                Text(room.code)
                    .font(.system(size: 38, weight: .bold, design: .monospaced))
                    .foregroundColor(Theme.gold)
                    .textSelection(.enabled)
                    .minimumScaleFactor(0.6)
                    // Letter by letter, not as a word.
                    .accessibilityLabel(L.t("together_code") + ": " + room.code.map(String.init).joined(separator: " "))
                if let link = app.api.absolute(Together.link(room.code)) {
                    ShareLink(item: link) { Label(L.t("together_send"), systemImage: "square.and.arrow.up") }
                        .buttonStyle(SoftButtonStyle())
                }
                Text(L.t("together_how")).font(.footnote).foregroundColor(Theme.textMuted)
                Button(L.t("together_start")) {
                    dismiss()
                    // The player opens over what is left when the sheet is gone.
                    Task {
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        PlayerPresenter.watch(app, itemId: itemId, at: room.position, room: room.code)
                    }
                }
                .buttonStyle(GoldButtonStyle())
            } else if let error {
                Text(error).foregroundColor(Theme.error)
            } else {
                ProgressView().tint(Theme.gold)
                Text(L.t("together_opening")).foregroundColor(Theme.textMuted)
            }
        }
        .task { await open() }
    }

    private func open() async {
        guard room == nil else { return }
        do {
            let seen = try? await app.api.watchState(of: itemId)
            let position = seen?.inProgress == true ? seen?.positionSeconds ?? 0 : 0
            let code = try await app.api.openRoom(itemId, at: position)
            let title = try? await app.api.room(code).title
            room = Opened(code: code, title: title ?? "", position: position)
        } catch {
            self.error = roomError(error)
        }
    }
}

/// Asks for a room's code or link and enters the room.
struct JoinRoomView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        TogetherSheet {
            Text(L.t("together_ask_code")).foregroundColor(Theme.textPrimary)
            TextField(L.t("together_code"), text: $typed)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.join)
                .focused($focused)
                .onSubmit(join)
                .padding(12)
                .background(Theme.white10)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                .onChange(of: typed) { _ in error = nil }
            if let error { Text(error).font(.footnote).foregroundColor(Theme.error) }
            Button(action: join) {
                if busy { ProgressView() } else { Text(L.t("together_join")) }
            }
            .buttonStyle(GoldButtonStyle())
            .disabled(busy)
        }
        .onAppear { focused = true }
    }

    private func join() {
        guard !busy else { return }
        guard let code = Together.normalize(typed) else {
            error = L.t("together_wrong_code")
            return
        }
        busy = true
        Task {
            do {
                let room = try await app.api.room(code)
                dismiss()
                try? await Task.sleep(nanoseconds: 600_000_000)
                PlayerPresenter.watch(app, itemId: room.itemId, at: room.position ?? 0, room: code)
            } catch {
                self.error = roomError(error)
            }
            busy = false
        }
    }
}

private struct TogetherSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .screen()
            .navigationTitle(L.t("together_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L.t("cancel")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
