import SwiftUI

/// Username and password for one server. The password is never stored.
struct LoginView: View {
    @EnvironmentObject private var app: AppModel
    let server: ServerEntry

    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case username, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Logo(height: 60).padding(.top, 40)
                VStack(spacing: 4) {
                    Text(L.t("login_subtitle")).foregroundColor(Theme.textBody)
                    Text(server.url).font(.caption).foregroundColor(Theme.textMuted)
                }
                VStack(spacing: 12) {
                    TextField(L.t("field_username"), text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .fieldStyle()
                    SecureField(L.t("field_password"), text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                        .fieldStyle()
                }
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundColor(Theme.error)
                        .multilineTextAlignment(.center)
                }
                Button(action: signIn) {
                    if busy {
                        HStack(spacing: 8) { ProgressView().tint(.black); Text(L.t("signing_in")) }
                    } else {
                        Text(L.t("sign_in"))
                    }
                }
                .buttonStyle(GoldButtonStyle())
                .disabled(busy || username.isEmpty || password.isEmpty)
            }
            .padding(24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .screen()
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            username = server.username ?? ""
            focus = username.isEmpty ? .username : .password
        }
    }

    private func signIn() {
        guard !busy, !username.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                try await app.login(server, username: username, password: password)
            } catch let e as UserMessage {
                error = e.text
            } catch {
                self.error = L.t("error_generic")
            }
            password = ""
            busy = false
        }
    }
}

extension View {
    /// Dark text field of the web panel.
    func fieldStyle() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(Theme.surface)
            .foregroundColor(Theme.textPrimary)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border, lineWidth: 1))
    }
}
