import SwiftUI
import Network
import AuthenticationServices
import StoreKit

enum Palette {
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let onAccent = Color(uiColor: .systemBackground)
    static let background = Color(red: 0.965, green: 0.952, blue: 0.925)
    static let ink = Color(red: 0.17, green: 0.20, blue: 0.18)
    static let accent = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.90, green: 0.57, blue: 0.49, alpha: 1)
        }
        return UIColor(red: 0.53, green: 0.27, blue: 0.20, alpha: 1)
    })
    static let muted = Color(red: 0.47, green: 0.48, blue: 0.43)
}

@main
struct MyLibraryApp: App {
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            MainTabs()
                .environmentObject(store)
                .tint(Palette.accent)
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @AppStorage("review.successfulAdditions") private var successfulAdditions = 0
    @AppStorage("review.hasRequested") private var hasRequestedReview = false
    @State private var scanning = false
    @State private var manualEntry = false
    @State private var manualDraft = BookDraft()

    var body: some View {
        TabView {
            ShelfView(onScan: { scanning = true }, onManual: {
                manualDraft = BookDraft()
                manualEntry = true
            })
                .tabItem { Label("书库", systemImage: "books.vertical") }
            SettingsView().tabItem { Label("设置", systemImage: "gearshape") }
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: requestReviewAfterAddingBooks) {
            ScanView(onFinish: recordAdditions)
        }
        .sheet(isPresented: $manualEntry, onDismiss: requestReviewAfterAddingBooks) {
            NewCopySheet(draft: $manualDraft, existingCopyCount: nil) { saved in
                if saved { recordAdditions(1) }
            }
        }
        .task { await store.refresh() }
        .task {
            let monitor = NWPathMonitor()
            let paths = AsyncStream<NWPath.Status> { continuation in
                monitor.pathUpdateHandler = { continuation.yield($0.status) }
                continuation.onTermination = { @Sendable _ in monitor.cancel() }
                monitor.start(queue: DispatchQueue(label: "library.network"))
            }
            for await path in paths where path == .satisfied { await store.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refresh() } }
        }
    }

    private func recordAdditions(_ count: Int) {
        guard !hasRequestedReview, count > 0 else { return }
        successfulAdditions += count
    }

    private func requestReviewAfterAddingBooks() {
        guard scenePhase == .active, !scanning, !manualEntry,
              !hasRequestedReview, successfulAdditions >= 3 else { return }
        hasRequestedReview = true
        requestReview()
    }
}

struct LoginCapabilities: Decodable {
    let email: Bool
    let apple: Bool
    let emailPassword: Bool?
}

enum EmailAction: String {
    case password, code = "login", register, reset

    var setsPassword: Bool { self == .register || self == .reset }

    func passwordIssue(_ password: String, confirmation: String) -> String? {
        guard setsPassword else { return nil }
        guard (8...128).contains(password.unicodeScalars.count),
              !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "请使用 8 至 128 个字符。"
        }
        guard password.utf8.elementsEqual(confirmation.utf8) else { return "两次输入的密码不一致。" }
        return nil
    }

    func proof(email: String, password: String, code: String, expectedUsername: String?) -> [String: String] {
        var fields = ["email": email]
        if self != .password { fields["code"] = code }
        if self != .code { fields["password"] = password }
        if self != .register { fields["expected_username"] = expectedUsername }
        return fields
    }
}

struct AccountIdentities: Decodable {
    let email: String?
    let apple: Bool
    let recentlyVerified: Bool
    let hasEmailPassword: Bool?
    func canUnbind(_ method: LoginView.BindingMethod) -> Bool {
        method == .email ? apple : email != nil
    }
}
private struct AppleChallenge: Decodable { let nonce: String; let challenge: String }
private struct AppleProof: Encodable {
    let challenge: String
    let identityToken: String
    let authorizationCode: String
    let expectedUsername: String?
}

struct LoginView: View {
    enum BindingMethod: String, Identifiable {
        case email, apple
        var id: Self { self }
        var name: String { self == .email ? "邮箱" : "Apple" }
        func isBound(in identities: AccountIdentities) -> Bool {
            self == .email ? identities.email != nil : identities.apple
        }
    }

    enum Purpose: Hashable, Identifiable {
        case signIn, reauthenticate, managePassword(String)
        var boundEmail: String? {
            if case .managePassword(let address) = self { return address }
            return nil
        }
        case reauthenticateForUnbinding(BindingMethod), bind(BindingMethod)
        var id: Self { self }
        var bindingMethod: BindingMethod? {
            if case .bind(let method) = self { return method }
            return nil
        }
        var isReauthentication: Bool {
            switch self {
            case .reauthenticate, .reauthenticateForUnbinding, .managePassword: true
            case .signIn, .bind: false
            }
        }
        var title: String {
            if boundEmail != nil { return "邮箱密码" }
            if let bindingMethod { return "绑定" + bindingMethod.name }
            return isReauthentication ? "验证账号" : "登录"
        }
    }

    private enum Field: Hashable { case email, code, password, confirmation }
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Field?
    let purpose: Purpose
    var onSuccess: () -> Void = {}
    @State private var email = ""
    @State private var action: EmailAction = .code
    @State private var password = ""
    @State private var confirmation = ""
    @State private var requestedEmail = ""
    @State private var code = ""
    @State private var resendAfter = Date.distantPast
    @State private var importLocal = false
    @State private var working = false
    @State private var message: String?
    @State private var capabilities: LoginCapabilities?
    @State private var loadingCapabilities = true
    @State private var capabilitiesError: String?
    @State private var challenge: AppleChallenge?
    @State private var completedLogin = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    introduction
                    if loadingCapabilities {
                        ProgressView("正在加载登录方式").frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        if let capabilitiesError {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(capabilitiesError).foregroundStyle(.secondary)
                                Button("重新加载") { Task { await loadCapabilities() } }
                            }
                        }
                        if showsEmail {
                            if canChooseAction && !isCodeStep && !action.setsPassword {
                                Picker("登录方式", selection: $action) {
                                    Text("邮箱密码").tag(EmailAction.password)
                                    Text("邮箱验证码").tag(EmailAction.code)
                                }
                                .pickerStyle(.segmented)
                                .onChange(of: action) { clearProof() }
                            }
                            emailFields
                        }
                        if purpose == .signIn && !store.signedIn && store.localCount > 0 && !isCodeStep && (showsEmail || showsApple) {
                            localImportChoice
                        }
                        if showsEmail { primaryAction }
                        if isCodeStep { resendAction }
                        if canChooseAction { emailOptions }
                        if showsApple && !isCodeStep {
                            if showsEmail {
                                HStack(spacing: 14) {
                                    Rectangle().fill(Color(uiColor: .separator)).frame(height: 0.5)
                                    Text("或").font(.footnote).foregroundStyle(.secondary)
                                    Rectangle().fill(Color(uiColor: .separator)).frame(height: 0.5)
                                }
                                .accessibilityHidden(true)
                            }
                            appleAction
                        }
                        if capabilitiesError == nil && !showsEmail && !showsApple {
                            Text("登录方式暂不可用，请稍后重试。").foregroundStyle(.secondary)
                            Button("重新加载") { Task { await loadCapabilities() } }
                        }
                    }
                    if let message {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("account.error")
                    }
                    privacyNotice
                }
                .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 28)
                .frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(purpose.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }.disabled(working)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成", systemImage: "checkmark") { focused = nil }
                }
            }
            .disabled(working)
            .interactiveDismissDisabled(working)
            .task { await loadCapabilities() }
            .onDisappear {
                clearProof()
                if completedLogin { Task { await store.refresh() } }
            }
            .onChange(of: code) { _, value in
                let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                if value != digits { code = digits }
            }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: isCodeStep ? "envelope.open" : "books.vertical")
                .font(.system(size: 32, weight: .regular)).foregroundStyle(Palette.accent)
                .accessibilityHidden(true).padding(.bottom, 10)
            Text(heading)
                .font(.largeTitle.weight(.semibold)).fontDesign(.serif)
                .accessibilityAddTraits(.isHeader)
            if isCodeStep {
                Text("验证码已发送至").foregroundStyle(.secondary)
                Text(requestedEmail).font(.subheadline.weight(.medium)).textSelection(.enabled)
                if purpose.boundEmail == nil {
                    Button("更换邮箱") {
                        clearProof()
                        focused = .email
                    }.font(.subheadline).frame(minHeight: 44)
                }
            } else {
                Text(introductionMessage).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var heading: String {
        if action == .register { return "注册账号" }
        if action == .reset { return "设置或重置密码" }
        if isCodeStep { return "输入验证码" }
        return purpose == .signIn ? "登录书隅" : purpose.title
    }

    private var introductionMessage: String {
        if action == .register { return "验证邮箱并设置密码。已有书库请登录原账号后绑定邮箱。" }
        if action == .reset { return "验证已绑定的邮箱后设置新密码。其他设备需要重新登录 App。" }
        return switch purpose {
        case .managePassword: "验证已绑定的邮箱后设置新密码。"
        case .signIn: "让藏书随你而行，登录后自动同步账号书库。"
        case .reauthenticate: "验证当前账号，继续管理你的书库。"
        case .reauthenticateForUnbinding(let method): "先验证当前账号，再解绑\(method.name)。"
        case .bind(.email): "绑定后，可以使用邮箱验证码登录同一份书库。"
        case .bind(.apple): "绑定后，可以使用 Apple 登录同一份书库。"
        }
    }

    private var emailFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isCodeStep ? "6 位验证码" : "邮箱地址").font(.subheadline.weight(.medium))
            if isCodeStep {
                TextField("输入验证码", text: $code)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .kerning(6).multilineTextAlignment(.center)
                    .focused($focused, equals: .code)
                    .padding(.horizontal, 16).frame(minHeight: 64)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("account.code")
                Text("10 分钟内有效；未收到时也请检查垃圾邮件。").font(.footnote).foregroundStyle(.secondary)
                if action.setsPassword { passwordFields }
            } else if let address = purpose.boundEmail {
                Text(address).textSelection(.enabled)
            } else {
                TextField("输入你的邮箱", text: $email)
                    .textContentType(action == .password ? .username : .emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused, equals: .email).submitLabel(.continue)
                    .onSubmit {
                        if action == .password { focused = .password }
                        else if validEmail { Task { await sendCode() } }
                    }
                    .padding(16).frame(minHeight: 56)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("account.email")
                if action == .password { passwordFields }
            }
        }
    }

    private var passwordFields: some View {
        Group {
            SecureField(action.setsPassword ? "设置新密码" : "输入密码", text: $password)
                .textContentType(action.setsPassword ? .newPassword : .password)
                .focused($focused, equals: .password)
                .padding(16).frame(minHeight: 56)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityIdentifier("account.password")
            if action.setsPassword {
                SecureField("再次输入新密码", text: $confirmation)
                    .textContentType(.newPassword)
                    .focused($focused, equals: .confirmation)
                    .padding(16).frame(minHeight: 56)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("account.confirmation")
                if !confirmation.isEmpty, let issue = action.passwordIssue(password, confirmation: confirmation) {
                    Text(issue).font(.footnote).foregroundStyle(.red)
                } else {
                    Text("8 至 128 个字符，避免纯数字、常用密码和与邮箱相似的密码。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private var emailOptions: some View {
        HStack {
            if action.setsPassword {
                Button("返回登录") { choose(.password) }
            } else {
                if purpose == .signIn {
                    Button("注册账号") { choose(.register) }
                    Spacer()
                }
                Button("设置或重置密码") { choose(.reset) }
            }
        }
        .font(.subheadline).frame(minHeight: 44)
    }

    private func clearProof() {
        requestedEmail = ""
        code = ""
        message = nil
        password = ""
        confirmation = ""
        focused = nil
    }

    private func choose(_ next: EmailAction) {
        clearProof()
        action = next
    }

    private var localImportChoice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("同时导入本机藏书", isOn: $importLocal).font(.subheadline.weight(.medium))
            Text("本机有 \(store.localCount) 册。" + (importLocal ? "登录后会加入账号书库。" : "默认继续独立保存在本机。"))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16).background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var ready: Bool {
        guard validEmail else { return false }
        if action == .password { return !password.isEmpty }
        if !isCodeStep { return true }
        return code.count == 6 && action.passwordIssue(password, confirmation: confirmation) == nil
    }

    private var primaryTitle: String {
        if action == .password { return purpose.title }
        if !isCodeStep { return "获取验证码" }
        if action == .register { return "注册并登录" }
        if action == .reset { return "保存密码并登录" }
        return purpose.bindingMethod != nil ? "验证并绑定" : "验证并继续"
    }

    private var primaryAction: some View {
        Button {
            focused = nil
            Task {
                if isCodeStep || action == .password {
                    let proof = action.proof(email: normalizedEmail, password: password, code: code,
                                             expectedUsername: purpose.isReauthentication ? store.username : nil)
                    await finish("email/\(action.rawValue)", proof: proof)
                } else { await sendCode() }
            }
        } label: {
            HStack(spacing: 10) {
                if working { ProgressView().tint(Palette.onAccent) }
                Text(primaryTitle)
                    .font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(Palette.onAccent).background(Palette.accent, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .opacity(ready ? 1 : 0.45)
        .accessibilityIdentifier("account.primaryAction")
    }

    private var resendAction: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(ceil(resendAfter.timeIntervalSince(context.date))))
            Button(seconds > 0 ? "\(seconds) 秒后可重新发送" : "重新发送验证码") { Task { await sendCode() } }
                .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44).disabled(seconds > 0)
        }
    }

    private var appleAction: some View {
        VStack(spacing: 10) {
            SignInWithAppleButton(purpose.bindingMethod != nil ? .continue : .signIn) { request in
                request.nonce = challenge?.nonce
            } onCompletion: { result in Task { await finishApple(result) } }
            .frame(height: 54).clipShape(RoundedRectangle(cornerRadius: 14)).disabled(challenge == nil)
            if challenge == nil {
                Button("重新准备 Apple 登录") { Task { await prepareApple() } }.font(.footnote)
            }
        }
    }

    private var privacyNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("登录后将同步账号及藏书信息，自动同步可在设置中管理。")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 20) {
                Link("隐私政策", destination: URL(string: ServerConfig.defaultURL + "/privacy/")!)
                Link("使用条款", destination: URL(string: ServerConfig.defaultURL + "/terms/")!)
            }.font(.footnote).frame(minHeight: 44)
        }
    }

    private var normalizedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var validEmail: Bool {
        normalizedEmail.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }
    private var isCodeStep: Bool { !requestedEmail.isEmpty && requestedEmail == normalizedEmail }
    private var canChooseAction: Bool {
        purpose.bindingMethod == nil && purpose.boundEmail == nil &&
            capabilities?.email == true && capabilities?.emailPassword == true
    }
    private var showsEmail: Bool {
        if purpose.bindingMethod == .apple { return false }
        if action == .password { return capabilities?.emailPassword == true }
        return capabilities?.email == true && (!action.setsPassword || capabilities?.emailPassword == true)
    }
    private var showsApple: Bool {
        capabilities?.apple == true && purpose.bindingMethod != .email && !action.setsPassword
    }

    private func loadCapabilities() async {
        loadingCapabilities = true; capabilitiesError = nil
        defer { loadingCapabilities = false }
        do {
            capabilities = try await store.accountRequest("capabilities/")
            if let address = purpose.boundEmail {
                email = address
                choose(.reset)
            } else if purpose.bindingMethod == nil && capabilities?.emailPassword == true {
                choose(.password)
            } else {
                choose(.code)
            }
        } catch {
            capabilities = nil
            capabilitiesError = error.localizedDescription
        }
        if showsApple { await prepareApple() }
    }

    private func sendCode() async {
        guard validEmail, action != .password, !working else { return }
        working = true; message = nil
        defer { working = false }
        let address = normalizedEmail
        do {
            let _: EmptyResponse = try await store.accountRequest("email/send/", method: "POST", body: ["email": address, "purpose": action.rawValue])
            requestedEmail = address; code = ""; resendAfter = Date().addingTimeInterval(60); focused = .code
        } catch { message = error.localizedDescription }
    }

    private func prepareApple() async {
        guard purpose != .signIn || !store.signedIn else { return }
        do {
            let path = purpose.bindingMethod != nil ? "apple/bind-challenge/" : "apple/challenge/"
            challenge = try await store.accountRequest(path, method: "POST", authorized: purpose.bindingMethod != nil)
        } catch { message = error.localizedDescription }
    }

    private func finishApple(_ result: Result<ASAuthorization, Error>) async {
        do {
            let authorization = try result.get()
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let identity = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
                  let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }),
                  let challenge else { throw LocalLibraryError.invalid("Apple 授权已失效，请重试。") }
            await finish("apple/login", proof: AppleProof(challenge: challenge.challenge, identityToken: identity, authorizationCode: code,
                                                   expectedUsername: purpose.isReauthentication ? store.username : nil))
        } catch let error as ASAuthorizationError where error.code == .canceled { return }
        catch { message = error.localizedDescription }
    }

    private func finish(_ endpoint: String, proof: Encodable) async {
        guard !working else { return }
        working = true; message = nil
        defer { working = false }
        do {
            if let method = purpose.bindingMethod {
                let _: EmptyResponse = try await store.accountRequest("\(method.rawValue)/bind/", method: "POST", body: proof, authorized: true)
            } else {
                let path = "account/\(endpoint)/"
                let login = try await store.authenticate(path: path, credentials: proof, reauthenticate: purpose.isReauthentication)
                do {
                    try await store.activateLogin(login, importLocal: purpose == .signIn && importLocal, synchronize: false)
                    completedLogin = true
                }
                catch { await store.cancelLogin(login); throw error }
            }
            onSuccess(); dismiss()
        } catch {
            message = error.localizedDescription
            if endpoint == "apple/login" { await prepareApple() }
        }
    }
}
