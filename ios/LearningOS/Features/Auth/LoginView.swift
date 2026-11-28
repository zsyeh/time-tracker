import AuthenticationServices
import SwiftUI
import UIKit

public struct LoginView: View {
    @Bindable public var sessionStore: AppSessionStore

    @State private var serverURL: String = APIClient.shared.baseURLString
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var showServerEditor: Bool = false

    private let webAuthPresenter = WebAuthContextProvider()

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 24) {
                        Spacer(minLength: geo.size.height > 700 ? 48 : 16)

                        VStack(spacing: 10) {
                            Image(systemName: "brain.head.profile.fill")
                                .font(.system(size: 56))
                                .foregroundStyle(.tint)
                                .symbolRenderingMode(.hierarchical)
                            Text("Learning OS")
                                .font(.largeTitle.bold())
                            Text("Timer · 数学 Drill · EI 892 专业课")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        AdaptiveGlassCard(cornerRadius: 22) {
                            VStack(spacing: 14) {
                                TextField("用户名", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .textContentType(.username)
                                    .padding(12)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

                                SecureField("密码", text: $password)
                                    .textContentType(.password)
                                    .padding(12)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                                    .onSubmit { submitPasswordLogin() }

                                if let err = errorMessage ?? sessionStore.authError {
                                    Label(err, systemImage: "exclamationmark.circle.fill")
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                Button {
                                    submitPasswordLogin()
                                } label: {
                                    HStack {
                                        if isSubmitting { ProgressView().tint(.white) }
                                        Text("密码登录")
                                            .font(.headline)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .disabled(isSubmitting || username.isEmpty || password.isEmpty)

                                Divider().padding(.vertical, 4)

                                Button {
                                    startPasskeyWebHandoff()
                                } label: {
                                    Label("使用 Passkey / Face ID 网页授权登录", systemImage: "faceid")
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.large)
                                .disabled(isSubmitting)
                            }
                        }
                        .frame(maxWidth: 440)

                        DisclosureGroup(isExpanded: $showServerEditor) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("主库 HTTPS-IP 地址（公开分享自动走规范域名）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("https://47.95.10.128", text: $serverURL)
                                    .keyboardType(.URL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(10)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                                Button("恢复默认 https://47.95.10.128") {
                                    serverURL = ServerConfig.defaultBaseURL
                                }
                                .font(.caption)
                            }
                            .padding(.top, 8)
                        } label: {
                            Label("服务器：\(serverURL)", systemImage: "server.rack")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 440)
                        .padding(.horizontal, 8)

                        Spacer(minLength: 24)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }

    private func submitPasswordLogin() {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                try await sessionStore.loginWithPassword(
                    serverURL: serverURL,
                    username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startPasskeyWebHandoff() {
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let device = UIDevice.current.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "iOS"
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
        guard let url = URL(string: "\(base)/api/mobile/auth/web-handoff/?device_name=\(device)&platform=\(platform)") else {
            errorMessage = "服务器地址格式无效"
            return
        }
        isSubmitting = true
        errorMessage = nil
        let authSession = ASWebAuthenticationSession(url: url, callbackURLScheme: "learningos") { callbackURL, err in
            Task { @MainActor in
                defer { isSubmitting = false }
                if let err {
                    if (err as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        errorMessage = err.localizedDescription
                    }
                    return
                }
                guard let callbackURL,
                      let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                      let code = comps.queryItems?.first(where: { $0.name == "code" })?.value else {
                    errorMessage = "未收到授权码，请重试"
                    return
                }
                do {
                    try await sessionStore.exchangeHandoffCode(serverURL: base, code: code)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        authSession.presentationContextProvider = webAuthPresenter
        authSession.prefersEphemeralWebBrowserSession = false
        authSession.start()
    }
}

private final class WebAuthContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
