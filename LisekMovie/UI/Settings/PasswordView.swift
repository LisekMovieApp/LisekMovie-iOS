import SwiftUI

/// New password, twice, and the current one unless the server asks for a new
/// password right after login (it does not check the temporary one then).
struct PasswordView: View {
    /// Shortest new password the server takes.
    static let minimumLength = 8

    @EnvironmentObject private var app: AppModel
    /// The session of a login that must change its password first; nil: the signed-in account.
    var restricted: Session?
    /// Called when the signed-in account's password was changed.
    var onChanged: () -> Void = {}

    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var busy = false
    @State private var blocked = false
    @State private var problem: UserMessage?
    @FocusState private var focus: Field?

    private enum Field { case current, new, again }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if restricted != nil {
                    Logo(height: 52).padding(.top, 24)
                    Text(L.t("password_change_required"))
                        .foregroundColor(Theme.textBody)
                        .multilineTextAlignment(.center)
                } else {
                    field("password_current", $current, .current, next: .new).textContentType(.password)
                }
                field("password_new", $new, .new, next: .again).textContentType(.newPassword)
                field("password_repeat", $again, .again, next: nil).textContentType(.newPassword)
                Text(L.f("password_hint", Self.minimumLength)).font(.footnote).foregroundColor(Theme.textMuted)
                ProblemText(problem: problem, blocked: $blocked)
                Button(L.t("password_save"), action: save)
                    .buttonStyle(GoldButtonStyle())
                    .disabled(busy || blocked)
                    .opacity(busy || blocked ? 0.5 : 1)
            }
            .padding(24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .screen()
        .navigationTitle(L.t("password_change"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focus = restricted == nil ? .current : .new }
    }

    private func field(_ key: String, _ text: Binding<String>, _ id: Field, next: Field?) -> some View {
        SecureField(L.t(key), text: text)
            .focused($focus, equals: id)
            .submitLabel(next == nil ? .done : .next)
            .onSubmit { if let next { focus = next } else { save() } }
            .fieldStyle()
    }

    /// Why the new password cannot be sent, or nil.
    static func fault(askCurrent: Bool, current: String, new: String, again: String) -> String? {
        if askCurrent && current.isEmpty { return "password_current_required" }
        if new.isEmpty || new != again { return "password_mismatch" }
        return new.count < minimumLength ? "password_too_short" : nil
    }

    private func save() {
        guard !busy, !blocked else { return }
        if let fault = Self.fault(askCurrent: restricted == nil, current: current, new: new, again: again) {
            problem = UserMessage(L.t(fault))
            return
        }
        busy = true
        problem = nil
        Task {
            do {
                try await app.changePassword(current: restricted == nil ? current : nil, new: new, restricted: restricted)
                onChanged()
            } catch {
                problem = error as? UserMessage ?? UserMessage(L.t("error_generic"))
            }
            busy = false
        }
    }
}
