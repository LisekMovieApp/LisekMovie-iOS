import SwiftUI

/// Username and password for one server, or a code approved on another device.
/// The password is never stored.
struct LoginView: View {
    @EnvironmentObject private var app: AppModel
    let server: ServerEntry

    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: UserMessage?
    /// Too many attempts: no new try until the countdown ends.
    @State private var blocked = false
    /// A login that must set a new password first.
    @State private var restricted: Session?
    /// The code shown while waiting for approval.
    @State private var code: DeviceCodeStart?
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
                ProblemText(problem: problem, blocked: $blocked)
                Button(action: signIn) {
                    if busy {
                        HStack(spacing: 8) { ProgressView().tint(.black); Text(L.t("signing_in")) }
                    } else {
                        Text(L.t("sign_in"))
                    }
                }
                .buttonStyle(GoldButtonStyle())
                .disabled(busy || blocked || username.isEmpty || password.isEmpty)
                .opacity(blocked ? 0.5 : 1)
                Button(L.t("sign_in_with_code"), action: askForCode)
                    .buttonStyle(SoftButtonStyle())
                    .disabled(busy)
            }
            .padding(24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .screen()
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(get: { restricted != nil }, set: { if !$0 { restricted = nil } })) {
            if let restricted { PasswordView(restricted: restricted) }
        }
        .navigationDestination(isPresented: Binding(get: { code != nil }, set: { if !$0 { code = nil } })) {
            if let code, let base = server.baseURL {
                CodeLoginView(server: server, base: base, start: code, onEnd: codeEnded)
            }
        }
        .onAppear {
            guard username.isEmpty else { return }
            username = server.username ?? ""
            focus = username.isEmpty ? .username : .password
        }
    }

    private func signIn() {
        guard !busy, !blocked, !username.isEmpty, !password.isEmpty else { return }
        busy = true
        problem = nil
        Task {
            do {
                restricted = try await app.login(server, username: username, password: password)
            } catch {
                problem = error as? UserMessage ?? UserMessage(L.t("error_generic"))
            }
            password = ""
            busy = false
        }
    }

    private func askForCode() {
        guard !busy, let base = server.baseURL else { return }
        busy = true
        problem = nil
        Task {
            do {
                code = try await app.api.startDeviceCode(base)
            } catch {
                let failure = error as? ApiError ?? .unreachable(error)
                // An older server has no device codes.
                problem = [400, 404, 405].contains(failure.status)
                    ? UserMessage(L.t("code_unsupported")) : AppModel.loginProblem(failure)
            }
            busy = false
        }
    }

    private func codeEnded(_ response: LoginResponse?, _ reason: UserMessage?) {
        code = nil
        problem = reason
        guard let response, let session = app.signedIn(server, response, username: response.user?.username ?? username) else { return }
        Task {
            // One screen closes before the next one opens.
            try? await Task.sleep(nanoseconds: 700_000_000)
            restricted = session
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
