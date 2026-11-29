import AuthenticationServices
import SwiftUI
import UIKit

public struct LoginView: View {
    @Bindable public var sessionStore: AppSessionStore

    @State private var serverURL: String = APIClient.shared.baseURLString
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var showPassword: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var showServerSheet: Bool = false

    @FocusState private var focusedField: Field?
    @Environment(\.colorScheme) private var colorScheme

    private enum Field {
        case username
        case password
    }

    private let webAuthPresenter = WebAuthContextProvider()

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    private var serverHostDisplay: String {
        if let url = URL(string: serverURL), let host = url.host, !host.isEmpty {
            return host
        }
        return serverURL
    }

    public var body: some View {
        ZStack {
            ambientBackground

            GeometryReader { geo in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: max(28, (geo.size.height - 560) / 2))

                        VStack(spacing: 26) {
                            brandHeader
                            loginCard
                            serverFooterPill
                        }
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 24)

                        Spacer(minLength: 32)
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .sheet(isPresented: $showServerSheet) {
            NavigationStack {
                Form {
                    Section {
                        TextField("https://47.95.10.128", text: $serverURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("主库服务地址（HTTPS）")
                    } footer: {
                        Text("数据接口与图片直连主库 HTTPS-IP，公开分享链接会自动转换为规范域名。")
                    }

                    Section {
                        Button("恢复默认地址（\(ServerConfig.defaultBaseURL)）") {
                            serverURL = ServerConfig.defaultBaseURL
                        }
                    }
                }
                .navigationTitle("服务器设置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showServerSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    // MARK: - Ambient Layered Backdrop

    private var ambientBackground: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12),
                    Color.indigo.opacity(colorScheme == .dark ? 0.08 : 0.04),
                    Color.clear,
                ],
                center: .top,
                startRadius: 20,
                endRadius: 520
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Brand Header

    private var brandHeader: some View {
        VStack(spacing: 14) {
            Image("BrandAvatar")
                .resizable()
                .scaledToFill()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.75), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 18, x: 0, y: 10)

            VStack(spacing: 6) {
                Text("Learning OS")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .tracking(-0.4)

                HStack(spacing: 6) {
                    featurePill("专注计时", icon: "stopwatch")
                    featurePill("数学 Drill", icon: "function")
                    featurePill("892 专业课", icon: "cpu")
                }
            }
        }
    }

    private func featurePill(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.caption2.weight(.medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.9), in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
        )
    }

    // MARK: - Clean Apple-HIG Login Card

    private var loginCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 11) {
                HStack(spacing: 10) {
                    Image(systemName: "person")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(focusedField == .username ? Color.accentColor : .secondary)
                        .frame(width: 20)

                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .submitLabel(.next)
                        .focused($focusedField, equals: .username)
                        .onSubmit { focusedField = .password }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            focusedField == .username ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.06),
                            lineWidth: focusedField == .username ? 1.5 : 0.75
                        )
                )

                HStack(spacing: 10) {
                    Image(systemName: "lock")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(focusedField == .password ? Color.accentColor : .secondary)
                        .frame(width: 20)

                    Group {
                        if showPassword {
                            TextField("密码", text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("密码", text: $password)
                        }
                    }
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focusedField, equals: .password)
                    .onSubmit { submitPasswordLogin() }

                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            focusedField == .password ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.06),
                            lineWidth: focusedField == .password ? 1.5 : 0.75
                        )
                )
            }

            if let err = errorMessage ?? sessionStore.authError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.footnote)
                    Text(err)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Button {
                submitPasswordLogin()
            } label: {
                HStack(spacing: 8) {
                    if isSubmitting {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    }
                    Text(isSubmitting ? "正在登录…" : "登录")
                        .font(.body.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    (isSubmitting || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                        ? AnyShapeStyle(Color.accentColor.opacity(0.42))
                        : AnyShapeStyle(Color.accentColor),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)

            HStack(spacing: 12) {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.75)
                Text("或")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.75)
            }
            .padding(.vertical, 2)

            Button {
                startPasskeyWebHandoff()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "faceid")
                        .font(.body.weight(.medium))
                    Text("Passkey / Face ID 快速授权")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)
        }
        .padding(22)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.06), radius: 22, x: 0, y: 12)
    }

    // MARK: - Subtle Server Pill

    private var serverFooterPill: some View {
        Button {
            showServerSheet = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.green.opacity(0.85))
                    .frame(width: 7, height: 7)
                Text("主库 \(serverHostDisplay)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.9), in: Capsule())
            .overlay(
                Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Auth Actions

    private func submitPasswordLogin() {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSubmitting, !trimmedUser.isEmpty, !password.isEmpty else { return }
        focusedField = nil
        isSubmitting = true
        errorMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                try await sessionStore.loginWithPassword(
                    serverURL: serverURL,
                    username: trimmedUser,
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
        focusedField = nil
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
