import AppKit
import FatherTongueCore
import Observation
import SwiftUI

struct PlanModel: Decodable, Identifiable, Equatable {
    let slug: String
    let display_name: String
    var id: String { slug }
    var title: String { "ChatGPT · " + display_name }
}

struct PlanAccount: Decodable {
    struct Choice: Decodable, Identifiable {
        var id: String { clientId }
        let clientId: String
        let label: String
        let signedIn: Bool
    }
    let signedIn: Bool
    let planEnabled: Bool
    let activeClientId: String?
    let accounts: [Choice]
    let pending: Bool
    let paused: Bool
    let error: String?
    let welcome: Bool
}

/// Private, line-framed commands over the pipes already owned by the app and its
/// bundled browser helper. The helper owns credentials and the OAuth callback.
@MainActor @Observable
final class ExternalServices {
    static let shared = ExternalServices()
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    private struct Reply: Decodable, Sendable {
        let id: String
        let account: PlanAccount?
        let models: [PlanModel]?
        let generation: String?
        let authorizationUrl: String?
        let text: String?
        let error: String?
    }
    private struct Pending {
        let continuation: CheckedContinuation<Reply, Error>
        let timer: Task<Void, Never>
    }
    @ObservationIgnored private var requests = [String: Pending]()
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    private(set) var account: PlanAccount?
    private(set) var models: [PlanModel] = []
    private(set) var generation: String?
    private(set) var updating = false
    var needsSignIn: Bool {
        switch account?.error {
        case "CHATGPT_SIGNIN_REQUIRED": true
        // An additional sign-in attempt can expire while the active plan is still available.
        case "CHATGPT_SIGNIN_EXPIRED", "CHATGPT_SIGNIN_INVALID", "PLAN_PERMISSION_REQUIRED": account?.planEnabled != true
        default: false
        }
    }

    var connectionKey: String {
        guard let account else { return "未接続" }
        if account.pending { return "ブラウザでChatGPTにログインしてください。" }
        if needsSignIn { return "もう一度ログインしてください" }
        if account.paused { return "利用上限に達しました" }
        if !account.signedIn { return "未接続" }
        return account.planEnabled ? "接続済み" : "プランの許可待ち"
    }

    var unavailableKey: String {
        if account?.paused == true { return Self.description("PLAN_LIMIT_REACHED") }
        if let error = account?.error { return Self.description(error) }
        if account?.pending == true { return Self.description("CHATGPT_SIGNIN_PENDING") }
        return ready ? "モデル一覧を更新してください。" : "Macの「外部サービス」でChatGPTの接続を確認してください。"
    }
    private(set) var message = ""
    var selection = ""
    var showWelcome = false
    var ready: Bool { !needsSignIn && account?.signedIn == true && account?.planEnabled == true && account?.paused == false && account?.pending == false }
    var available: [PlanModel] { ready ? models : [] }

    func connect(_ pipe: FileHandle) {
        input = pipe
        perform("status")
    }

    func disconnect() {
        input = nil
        monitor?.cancel()
        monitor = nil
        generation = nil
        account = nil
        models = []
        updating = false
        for id in Array(requests.keys) { finish(id, .failure(AudioFailure("接続を確認してください。"))) }
    }

    private func finish(_ id: String, _ result: Result<Reply, Error>) {
        guard let pending = requests.removeValue(forKey: id) else { return }
        pending.timer.cancel()
        pending.continuation.resume(with: result)
    }

    func receive(_ line: String) {
        guard let value = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)) else { return }
        if let error = value.error {
            finish(value.id, .failure(AudioFailure(Self.description(error))))
        } else {
            finish(value.id, .success(value))
        }
    }

    private func send(_ fields: [String: String]) throws {
        guard let input else { throw AudioFailure("接続を確認してください。") }
        let json = try JSONEncoder().encode(fields)
        guard json.count < 120_000 else { throw AudioFailure("文章を短くして再試行してください。") }
        try input.write(contentsOf: Data("PLAN ".utf8) + json + Data([10]))
    }

    private func cancel(_ id: String, timeout: Bool = false) {
        guard requests[id] != nil else { return }
        try? send(["id": id, "action": "abort"])
        if timeout { finish(id, .failure(AudioFailure("ChatGPTからの応答を確認できませんでした。"))) }
        else { finish(id, .failure(CancellationError())) }
    }

    private func request(_ action: String, _ fields: [String: String] = [:]) async throws -> Reply {
        try Task.checkCancellation()
        let id = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(100)) } catch { return }
                    self?.cancel(id, timeout: true)
                }
                requests[id] = Pending(continuation: continuation, timer: timer)
                do { try send(fields.merging(["id": id, "action": action]) { _, new in new }) }
                catch { finish(id, .failure(error)) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
    }

    private func apply(_ reply: Reply) {
        guard let state = reply.account else { return }
        if reply.generation != generation || account == nil {
            selection = state.activeClientId ?? ""
            generation = reply.generation
            models = []
        }
        account = state
        if let catalog = reply.models { models = catalog }
        if !state.planEnabled { models = [] }
        if let error = state.error, !state.pending { message = Self.description(error) }
    }

    func perform(_ operation: String, client: String? = nil, language: InterfaceLanguage = .system) {
        guard input != nil, !updating else { return }
        updating = true
        message = ""
        Task {
            defer { updating = false }
            do {
                if operation != "status" && operation != "refresh" {
                    var fields = client.map { ["clientId": $0] } ?? [:]
                    if operation == "signin" {
                        fields["success"] = language.text("ChatGPTにログインしました。fathertongueの設定に戻ってください。")
                        fields["failure"] = language.text("ChatGPTにログインできませんでした。fathertongueの設定でもう一度お試しください。")
                    }
                    let reply = try await request(operation, fields)
                    if operation == "signin" {
                        guard let address = reply.authorizationUrl, let url = URL(string: address),
                              url.scheme == "https", url.host == "auth.openai.com",
                              url.user == nil, url.password == nil, url.port == nil,
                              url.path == "/api/accounts/authorize", NSWorkspace.shared.open(url) else {
                            _ = try? await request("cancel")
                            throw AudioFailure("ブラウザでChatGPTにログインしてください。")
                        }
                    }
                }
                apply(try await request("status"))
                if (ready && models.isEmpty) || operation == "refresh" {
                    apply(try await request("refresh"))
                }
            } catch {
                if input != nil, let state = try? await request("status") { apply(state) }
                message = AudioFailure.displayKey(error, fallback: "ChatGPTに接続できませんでした。通信環境を確認してもう一度お試しください。")
            }
            monitor?.cancel()
            if account?.pending == true {
                monitor = Task {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    self.perform("status")
                }
            }
        }
    }

    func generate(_ text: String, model: PlanModel, generation: String, source: SpeechLanguage,
                  target: SpeechLanguage? = nil, style: String? = nil) async throws -> String {
        guard generation == self.generation, available.contains(model) else {
            throw AudioFailure(unavailableKey)
        }
        var data = ["generation": generation, "model": model.id, "text": text, "source": source.rawValue]
        data["target"] = target?.rawValue
        data["style"] = style
        do {
            let reply = try await request(target == nil ? "edit" : "translate", data)
            try Task.checkCancellation()
            guard let result = reply.text, !result.isEmpty, self.generation == generation else {
                throw AudioFailure("ChatGPTからの応答を確認できませんでした。")
            }
            return result
        } catch {
            if !Task.isCancelled { perform("status") }
            throw error
        }
    }

    func edit(_ text: String, profile: WritingProfile, language: SpeechLanguage) async throws -> String {
        guard let generation, let owner = account?.activeClientId, owner == profile.planAccount,
              let model = available.first(where: { $0.id == profile.planModel }) else {
            throw AudioFailure(unavailableKey)
        }
        let tone: String
        switch profile.style {
        case .natural: tone = "Keep the speaker's tone. Write naturally."
        case .business: tone = "Concise, professional. Do not add greetings or signatures."
        case .custom: tone = String(profile.prompt.prefix(500))
        case .verbatim: return text
        }
        guard !tone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AudioFailure("整形の指示を入力してください")
        }
        var finished = ""
        for piece in TextSegment.split(text) {
            try Task.checkCancellation()
            switch piece {
            case .literal(let value): finished += value
            case .translate(let value):
                let result = try await generate(value, model: model, generation: generation, source: language, style: tone)
                guard result.count <= max(80, value.count * 3) else { throw AudioFailure("文章を整形できませんでした") }
                finished += result
            }
        }
        return finished
    }

    static func description(_ code: String) -> String {
        switch code {
        case "CHATGPT_SIGNIN_REQUIRED": "Macの「外部サービス」でChatGPTの接続を確認してください。"
        case "CHATGPT_SIGNIN_INVALID", "CHATGPT_SIGNIN_EXPIRED": "ChatGPTにもう一度ログインしてください。"
        case "PLAN_PERMISSION_REQUIRED": "ChatGPTにログインし、プランの利用を許可してください。"
        case "PLAN_NOT_ELIGIBLE": "このアカウントではプランを利用できません。別のアカウントを選択してください。"
        case "CHATGPT_ACCOUNT_CHANGED": "ChatGPTのアカウントが切り替わりました。もう一度モデルを選択してください。"
        case "CHATGPT_STATE_UNREADABLE": "ChatGPTのログイン情報を読み込めませんでした。アプリを開き直してください。"
        case "CHATGPT_STATE_UNWRITABLE": "ChatGPTのログイン情報をこのMacに保存できませんでした。"
        case "CHATGPT_AUTH_UNAVAILABLE", "PLAN_REQUEST_FAILED": "ChatGPTに接続できませんでした。通信環境を確認してもう一度お試しください。"
        case "UPSTREAM_RATE_LIMITED", "PLAN_USAGE_UNAVAILABLE": "しばらく待ってからChatGPTでもう一度お試しください。"
        case "PLAN_UNSUPPORTED": "選択したChatGPTモデルではこの操作を利用できません。別のモデルを選択してください。"
        case "PLAN_OUTPUT_TOO_LARGE": "文章を短くして再試行してください。"
        case "CHATGPT_SIGNIN_DECLINED": "ログインをキャンセルしました。"
        case "CHATGPT_REVOCATION_UNCONFIRMED": "Macからログアウトしました。ChatGPTの設定でも接続を確認してください。"
        case "PLAN_LIMIT_REACHED": "ChatGPTの利用枠に達しました。利用状況を確認してください。"
        case "SERVER_BUSY": "翻訳が終わってからもう一度お試しください。"
        case "MODEL_UNAVAILABLE", "CHATGPT_MODELS_UNAVAILABLE": "モデル一覧を更新してください。"
        case "CHATGPT_SIGNIN_PENDING": "ブラウザでChatGPTにログインしてください。"
        case "CHATGPT_ACCOUNT_LIMIT": "アカウントの登録上限に達しました。"
        default: "ChatGPTからの応答を確認できませんでした。"
        }
    }
}

struct ExternalServicesPanel: View {
    @ObservedObject var ui: PanelSettings
    @Bindable var service: ExternalServices

    var body: some View {
        SettingsGroup(title: "ChatGPT", manageTitle: "") {
            if ui.bridgeStatus != "利用可能" {
                LabeledContent(ui.t("接続"), value: ui.t(ui.bridgeStatus))
                if let error = ui.bridgeError { Text(ui.t(error)).font(.callout).foregroundStyle(.secondary) }
                if ui.bridgeStatus == "起動できませんでした" { Button(ui.t("再試行")) { ui.retryBridge() } }
            } else if let state = service.account {
                LabeledContent(ui.t("接続")) {
                    if state.pending { ProgressView().controlSize(.small) }
                    if service.ready {
                        Label(ui.t(service.connectionKey), systemImage: "checkmark.circle.fill")
                    } else {
                        Text(ui.t(service.connectionKey))
                    }
                }
                if !state.accounts.isEmpty {
                    Picker(ui.t("アカウント"), selection: $service.selection) {
                        ForEach(state.accounts) { choice in
                            Text(choice.label).tag(choice.id)
                        }
                        Divider()
                        Text(ui.t("別のアカウントを追加…")).tag("")
                    }
                    .disabled(service.updating || state.pending)
                }
                HStack {
                    let chosen = state.accounts.first { $0.id == service.selection }
                    if state.pending {
                        Button(ui.t("ログインをキャンセル")) { service.perform("cancel") }
                    } else if let chosen, chosen.signedIn, chosen.id != state.activeClientId {
                        Button(ui.t("このアカウントを使う")) { service.perform("select", client: chosen.id) }
                    } else if chosen?.signedIn != true || !state.planEnabled || service.needsSignIn {
                        Button(ui.t("ChatGPTで続ける")) {
                            service.perform("signin", client: chosen?.id, language: ui.interfaceLanguage)
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("services.signin")
                    }
                    if state.signedIn && state.activeClientId == service.selection && !state.pending {
                        Button(ui.t("ログアウト")) { service.perform("signout") }
                            .accessibilityIdentifier("services.signout")
                    }
                    if state.planEnabled && !state.pending {
                        Button(ui.t("モデル一覧を更新")) { service.perform("refresh") }
                        if state.paused { Button(ui.t("再開")) { service.perform("resume") } }
                    }
                }.disabled(service.updating)
                if state.planEnabled {
                    LabeledContent(ui.t("利用状況")) {
                        Link(ui.t("ChatGPTの利用枠を確認"), destination: ExternalServices.usage)
                    }
                }
            } else { ProgressView().controlSize(.small) }
            if !service.message.isEmpty { Text(ui.t(service.message)).foregroundStyle(.orange) }
        }
        .onAppear { service.perform("status") }
        .onChange(of: service.account?.welcome == true && !service.updating, initial: true) { _, welcome in
            service.showWelcome = welcome
        }
        .alert(ui.t("ChatGPTに接続しました"), isPresented: $service.showWelcome) {
            Button(ui.t("確認しました")) { service.perform("welcome") }
        } message: {
            Text(ui.t("ChatGPTを選ぶと、プランの利用枠またはクレジットを使います。利用状況はChatGPTの設定で確認できます。"))
        }
        Text(ui.t("通常はMac内で処理します。ChatGPTを選んだときだけ、対象の文章をOpenAIに送信します。接続はこのMacとブラウザ拡張で共通です。"))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
