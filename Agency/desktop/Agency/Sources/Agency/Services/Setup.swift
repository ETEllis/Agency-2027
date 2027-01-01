import Foundation
import Observation
@preconcurrency import AVFoundation
@preconcurrency import Speech

/// A receipt belongs to this installation and the paired endpoint. No login
/// challenge, secret, message, or provider key belongs in UserDefaults.
struct SetupPreferences: Sendable {
    let key: String
    private let voiceKey: String
    private let configured: Bool
    enum Result: String { case later, complete }

    init(origin: String, device: String, pin: String = "", configured: Bool = false) {
        let scope = OfficeIdentity.hash(Data([origin,device,pin].joined(separator:"\n").utf8))
        key = "agency.setup.2." + scope
        voiceKey = "agency.setup.1." + scope
        self.configured = configured
    }
    func shouldOffer(_ defaults: UserDefaults = .standard) -> Bool {
        !configured && Result(rawValue: defaults.string(forKey: key) ?? "") == nil
    }
    func end(_ result: Result, in defaults: UserDefaults = .standard) {
        defaults.set(result.rawValue, forKey: key)
    }
    func saveOutput(office: Bool, voice: String, in defaults: UserDefaults = .standard) {
        defaults.set(office, forKey: voiceKey + ".officeVoice")
        defaults.set(voice, forKey: voiceKey + ".deviceVoice")
    }
    func usesOffice(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: voiceKey + ".officeVoice") }
    func speaker(_ defaults: UserDefaults = .standard) -> String { defaults.string(forKey: voiceKey + ".deviceVoice") ?? "" }
}

struct SetupStatus: Decodable, Sendable {
    struct Login: Decodable, Sendable {
        let available, signedIn: Bool
        let method, state: String
        var message, verificationUri, userCode: String?
        var pending: Bool { state == "starting" || state == "pending" }
        var eligible: Bool { available && signedIn && method == "chatgpt" }
        var verification: URL? {
            guard state == "pending", let raw = verificationUri,
                  raw == "https://auth.openai.com/codex/device",
                  let userCode, (4...32).contains(userCode.utf8.count),
                  userCode.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                      (48...57).contains($0) || $0 == 45 }) else { return nil }
            return URL(string:raw)
        }
    }
    let codex: Login
    let defaultModel: String?
    let localOnly: Bool
    let configured: Bool?
}

struct SetupCatalog: Decodable, Sendable {
    struct Model: Codable, Sendable, Equatable, Identifiable {
        let id: String
        var name: String?
        @Values var efforts: [String] = []
        var defaultEffort: String?
        var context: Int?
        var source: String?
        var label: String { name?.nonempty ?? id }
        func levelLabel(_ level:String, provider:String) -> String {
            if provider == "ollama" && Set(levels) == ["none","high"] {
                if level == "none" { return "Off" }
                if level == "high" { return "On" }
            }
            return level.capitalized
        }
        static func contextLimit(_ advertised:Int?, local:Bool) -> Int {
            guard let advertised, advertised > 0 else { return local ? 4096 : 0 }
            return min(local ? 4096 : 4_000_000,advertised)
        }
        var levels: [String] {
            var seen: Set<String> = ["", "auto", "default", "inherit", "unsupported"]
            return efforts.filter { seen.insert($0).inserted }
        }
    }
    let provider: String
    let models: [Model]?
    var choices: [Model] {
        var used = Set<String>()
        return (models ?? []).filter { !$0.id.isEmpty && used.insert($0.id).inserted }
    }
}

/// This is an inventory, not a permission or an inference result. The
/// office may know an account's voice names before a key is connected.
struct SetupScan: Decodable, Sendable {
    struct Provider: Decodable, Identifiable, Sendable {
        let id, name, provider, baseURL, method: String
        let configured: Bool
        let profileID, detail, loginURL: String
        let models: [SetupCatalog.Model]?
        var connection: SetupProvider? { SetupProvider(rawValue:provider) }
        var local: Bool { method == "local" || connection?.isHosted(baseURL) == false }
        var entries: [SetupCatalog.Model] { SetupCatalog(provider:provider,models:models).choices }
        func exactProfile(_ state: OfficeState) -> ModelProfile? {
            guard let profile = state.profile(profileID), profile.provider == provider,
                  profile.baseURL == baseURL else { return nil }
            return profile
        }
        func profileAction(_ model: ModelProfile, key: String?) -> OfficeAction {
            let credential = provider == "codex" ? nil : key?.nonempty
            let source = configured && credential == nil && provider == model.provider && baseURL == model.baseURL
                ? profileID.nonempty : nil
            return .init(action:"profile", id:source, profile:model, key:credential)
        }
    }
    struct VoiceGroup: Decodable, Identifiable, Sendable {
        let id, name: String
        let configured, ready: Bool
        let models: [String]?
        let voices: [SpeakerChoice]?
        let source, detail, loginURL: String
        var entries: [SpeakerChoice] {
            var seen = Set<String>()
            return (voices ?? []).filter { $0.provider == id && $0.id.hasPrefix(id + ":") && seen.insert($0.id).inserted }
        }
        var verified: Bool { configured && ready && (source == "provider" || source == "device") }
    }
    struct Choice: Identifiable, Sendable {
        let provider: Provider
        let model: SetupCatalog.Model
        var id: String { provider.id + "\n" + model.id }
    }
    let providers: [Provider]?
    let voices: [VoiceGroup]?
    let localOnly: Bool
    var onDevice: Bool?

    func providers(onDevice:Bool) -> [Provider] {
        var seen = Set<String>()
        return (providers ?? []).filter { p in
            guard let type = p.connection, type.accepts(p.baseURL), !p.id.isEmpty,
                  !onDevice || (!p.local && type != .codex) else { return false }
            return seen.insert(p.id).inserted
        }
    }
    func choices(onDevice:Bool) -> [Choice] {
        providers(onDevice:onDevice).flatMap { provider in
            provider.entries.map { Choice(provider:provider,model:$0) }
        }
    }
    func groups(onDevice:Bool) -> [VoiceGroup] {
        var seen = Set<String>()
        return (voices ?? []).filter { (!onDevice || $0.id != "local") && seen.insert($0.id).inserted }
    }
    static func accountURL(_ raw: String?) -> URL? {
        guard let raw, let parts = URLComponents(string:raw), parts.scheme == "https",
              let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443,
              ["platform.openai.com","console.anthropic.com","platform.claude.com","aistudio.google.com",
               "openrouter.ai","platform.deepseek.com","console.groq.com","console.mistral.ai","console.x.ai",
               "api.together.ai","platform.kimi.ai","fireworks.ai","platform.minimax.io","z.ai",
               "modelstudio.console.alibabacloud.com","elevenlabs.io","fish.audio"].contains(host) else { return nil }
        return parts.url
    }
}

enum SetupProvider: String, Identifiable, CaseIterable, Sendable {
    case codex, responses, openai, anthropic, gemini, openrouter, compatible, ollama, lmstudio, mlx
    var id: String { rawValue }
    var name: String {
        switch self {
        case .codex: "ChatGPT"
        case .responses: "OpenAI Responses"
        case .openai: "OpenAI Chat"
        case .anthropic: "Anthropic"
        case .gemini: "Google Gemini"
        case .openrouter: "OpenRouter"
        case .compatible: "OpenAI-compatible"
        case .ollama: "Ollama"
        case .lmstudio: "LM Studio"
        case .mlx: "MLX"
        }
    }
    var localService: Bool { self == .ollama || self == .lmstudio || self == .mlx }
    var customAddress: Bool { self == .compatible || localService }
    var placeholder: String {
        switch self {
        case .ollama: "http://127.0.0.1:11434"
        case .lmstudio: "http://127.0.0.1:1234/v1"
        case .mlx: "http://127.0.0.1:8080/v1"
        default: "https://example.com/v1"
        }
    }
    func isHosted(_ address: String, model: String = "") -> Bool {
        if [":cloud", "@cloud", "-cloud"].contains(where: model.lowercased().contains) { return true }
        if address.trimmed.isEmpty { return !localService }
        let name = URLComponents(string: address.trimmed)?.host?.lowercased() ?? ""
        return !["localhost","127.0.0.1","[::1]","::1"].contains(name)
    }
    func accepts(_ address: String) -> Bool {
        guard !address.trimmed.isEmpty else { return self != .compatible }
        guard let parts = URLComponents(string: address.trimmed), parts.host?.nonempty != nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return false }
        return parts.scheme == "https" || (parts.scheme == "http" && !isHosted(address))
    }
}

extension StudioAPI {
    func setupStatus(action: String? = nil) async throws -> SetupStatus {
        let payload = try action.map { try JSONEncoder().encode(["action": $0]) }
        return try await fetch(action == nil ? "setup" : "setup/login", body: payload)
    }
    func catalogRequest(_ provider: String, address: String, secret: String, profileID: String = "",
                        model: String = "") throws -> URLRequest {
        let body = try JSONEncoder().encode([
            "provider": provider, "baseURL": provider == "codex" ? "" : address.trimmed,
            "key": provider == "codex" ? "" : secret.trimmed,
            "profileID": profileID, "model": model.trimmed
        ])
        return try request("setup/catalog",body:body)
    }
    func setupModels(_ provider: String, address: String, secret: String, profileID: String = "",
                     model: String = "") async throws -> [SetupCatalog.Model] {
        let request = try catalogRequest(provider,address:address,secret:secret,profileID:profileID,model:model)
        let (raw,_) = try await data(request)
        let catalog = try JSONDecoder().decode(SetupCatalog.self,from:raw)
        guard catalog.provider == provider else { throw StudioError.issue("The model list came from a different provider.") }
        return catalog.choices
    }
}

extension Studio {
    var setupPreferences: SetupPreferences {
        SetupPreferences(origin: usingEmbeddedDevice ? "on-device" : address, device: device.id,
            pin: api?.identity.fingerprint ?? "",
            configured: owner && state.available.contains { $0.id == state.defaultModel && $0.ready })
    }
    var preferredModel: String {
        state.preferredProfile(owner: owner)?.id ?? ""
    }
}

extension OfficeState {
    func preferredProfile(owner: Bool) -> ModelProfile? {
        let choices = available.filter { owner || $0.local }
        return choices.first { $0.id == defaultModel && $0.ready }
            ?? choices.first { $0.id == "local" && $0.ready }
            ?? choices.first { $0.local && $0.ready }
            ?? choices.first { $0.local }
    }
}

@MainActor @Observable
final class OfficeSetup {
    enum Page: Equatable { case account, model, voice }
    enum ModelMode: Equatable { case choose, manual, saved }
    enum Consent { case test, synthesis }
    let studio: Studio
    let zone: UUID
    let preferences: SetupPreferences
    private(set) var mobileOffice = false
    private(set) var page = Page.account
    private(set) var busy = false
    private(set) var scanning = false
    private(set) var scanIssue: String?
    private(set) var scanProviders: [SetupScan.Provider] = []
    private(set) var scannedModels: [SetupScan.Choice] = []
    private(set) var voiceGroups: [SetupScan.VoiceGroup] = []
    private(set) var source: SetupScan.Provider?
    private var verifiedVoices = Set<String>()
    var modelQuery = ""
    private var pendingVoice: (String,String)?
    @ObservationIgnored private var scanTask: Task<Void,Never>?
    private(set) var status: SetupStatus?
    private(set) var issue: String?
    private(set) var note: String?
    private(set) var provider = SetupProvider.codex
    private(set) var mode = ModelMode.choose
    private(set) var models: [SetupCatalog.Model] = []
    private(set) var modelID = ""
    private(set) var connectedID = ""
    private(set) var testedID = ""
    private(set) var savedID = ""
    var address = ""
    var key = ""
    var manual = ""
    var effort = "auto"
    var consent: Consent?
    private(set) var voices: SpeechSettings?
    private(set) var voiceProvider = "device"
    private(set) var choices: [SpeakerChoice] = []
    private(set) var nextPage = ""
    private(set) var voiceHelp = ""
    private(set) var voiceIssue: String?
    private(set) var askInProgress = false
    var fast = ""
    var review = ""
    var voiceID = ""
    var voiceModel = ""
    var voiceKey = ""
    var voiceSearch = ""
    var speaker: String
    var stt = "local"
    var speakers: [DeviceSpeaker] = []
    var playback: Playback?
    @ObservationIgnored private var operation: Task<Void,Never>?
    @ObservationIgnored private var watcher: Task<Void,Never>?
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored private var initiatedLogin = false
    @ObservationIgnored private var active = true

    init(studio: Studio) {
        self.studio = studio
        self.zone = studio.zone
        self.mobileOffice = studio.usingEmbeddedDevice
        self.preferences = studio.setupPreferences
        self.speaker = preferences.speaker()
    }

    var current: Bool { active && studio.zone == zone && studio.paired }
    var signedIn: Bool { status?.codex.eligible == true }
    var configured: Bool { status?.configured == true }
    var loginPending: Bool { status?.codex.pending == true }
    var savedProfiles: [ModelProfile] { studio.state.available.filter { studio.owner || $0.local } }
    var saved: ModelProfile? { savedProfiles.first { $0.id == savedID } }
    var selectedModel: String { mode == .manual ? manual.trimmed : modelID }
    var metadata: SetupCatalog.Model? { models.first { $0.id == selectedModel } }
    var effective: ModelProfile? { studio.state.profile(connectedID) }
    var hosted: Bool {
        if mode == .saved { return saved?.local != true }
        return provider.isHosted(address, model: selectedModel)
    }
    var needsPolicy: Bool {
        guard studio.owner && studio.state.localOnly else { return false }
        return page == .voice ? !["device","local"].contains(voiceProvider) : hosted
    }
    var canTest: Bool {
        guard current, studio.owner, studio.canSubmit, !needsPolicy, !busy else { return false }
        if mode == .saved { return saved != nil }
        return (!requiresKey || !key.trimmed.isEmpty || !connectedID.isEmpty) && provider.accepts(address) && !selectedModel.isEmpty && (provider != .codex || signedIn)
    }
    var selectedVoiceProvider: SpeechProvider? { voices?.providers.first { $0.id == voiceProvider } }
    var selectedVoice: SpeakerChoice? { choices.first { $0.id == voiceID } }
    var localHandsFree: Bool {
        let voiceLocal = voiceProvider == "device" || voiceProvider == "local"
        return voiceLocal && VoiceTurn.canAutomate(fast:fast,deep:review,in:studio.state)
    }
    var canApplyVoice: Bool {
        guard !busy, current, !needsPolicy else { return false }
        if !studio.owner { return voiceProvider == "device" }
        guard voices != nil, studio.canSubmit, savedProfiles.contains(where: { $0.id == fast && $0.ready }),
              review.isEmpty || savedProfiles.contains(where: { $0.id == review && $0.ready }) else { return false }
        if voiceProvider == "device" { return true }
        guard usableChoice, let provider = selectedVoiceProvider, provider.ready, provider.tts,
              voiceID.hasPrefix(provider.id + ":"), !voiceID.isEmpty else { return false }
        return provider.models.isEmpty || provider.models.contains(voiceModel)
    }

    private func checkedAPI() throws -> StudioAPI {
        guard current, studio.owner, let api = studio.api, !Task.isCancelled else { throw CancellationError() }
        return api
    }
    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        guard current, !busy else { return }
        issue = nil
        note = nil
        busy = true
        let id = UUID()
        runID = id
        operation = Task { [weak self] in
            guard let self else { return }
            defer {
                if id == self.runID {
                    self.operation = nil
                    self.busy = false
                }
            }
            do { try await body() }
            catch {
                if current, !Task.isCancelled, id == runID { issue = explanation(error) }
            }
        }
    }
    private func explanation(_ error: Error) -> String {
        switch error {
        case StudioError.server(404, _): "This office needs the latest Agency host for setup. You can still use Settings."
        case is DecodingError: "This office sent an older setup format. Check the host version."
        case is URLError: "Couldn’t reach the office. Check the connection and try again."
        default: error.localizedDescription
        }
    }
    var modelCount: Int { scannedModels.count }
    var voiceCount: Int { speakers.count + voiceGroups.reduce(0) { $0 + $1.entries.count } }
    var currentGroup: SetupScan.VoiceGroup? { voiceGroups.first { $0.id == voiceProvider } }
    var selectedAccount: SetupScan.Provider? { source }
    var requiresKey: Bool { source?.method == "api" && source?.configured == false }
    var manualConnection: Bool { source == nil }
    var quickModels: [SetupScan.Choice] {
        let filter = modelQuery.trimmed
        guard !filter.isEmpty else { return scannedModels }
        return scannedModels.filter {
            $0.model.label.localizedStandardContains(filter) || $0.model.id.localizedStandardContains(filter) ||
                $0.provider.name.localizedStandardContains(filter)
        }
    }
    var usableChoice: Bool {
        if voiceProvider == "device" || voiceProvider == "local" { return true }
        return selectedVoiceProvider?.ready == true && verifiedVoices.contains(voiceID)
    }

    /// Fetch once on appearance, and after an explicit authorization change.
    /// Slow provider discovery does not block pairing or local choices.
    func scan() {
        guard studio.owner, current, let api = studio.api else { return }
        scanTask?.cancel()
        scanning = true
        scanIssue = nil
        scanTask = Task { [weak self] in
            do {
                let result: SetupScan = try await api.fetch("setup/scan")
                guard let self, !Task.isCancelled, self.current else { return }
                self.mobileOffice = self.studio.usingEmbeddedDevice || result.onDevice == true
                self.scanProviders = result.providers(onDevice:self.mobileOffice)
                self.scannedModels = result.choices(onDevice:self.mobileOffice)
                self.voiceGroups = result.groups(onDevice:self.mobileOffice)
                self.scanning = false
                if self.page == .voice && self.voiceProvider != "device" && !self.busy {
                    self.fillSpeakers()
                }
            } catch {
                guard let self, !Task.isCancelled, self.current else { return }
                self.scanning = false
                self.scanIssue = "Some connections couldn’t be checked. Scan again or add one manually."
            }
        }
    }

    func chooseScanned(_ target:SetupScan.Provider, selected:String? = nil) {
        guard !busy, studio.owner, let kind = target.connection else { return }
        if kind == .codex && !signedIn { chatGPT(); return }
        cancelLogin()
        enterModel(kind)
        source = target
        address = target.baseURL
        let profile = target.exactProfile(studio.state)
        models = target.entries
        modelID = selected ?? profile?.model ?? models.first?.id ?? ""
        if let profile, profile.model == modelID {
            if !models.contains(where:{ $0.id == profile.model }) {
                models.insert(.init(id:profile.model,name:profile.name),at:0)
            }
            reuse(profile)
        }
        if !needsPolicy && !requiresKey {
            if models.isEmpty { loadModels() }
            else if kind == .ollama && metadata?.source != "model" { loadDetails() }
        }
    }
    private func reuse(_ profile:ModelProfile) {
        guard key.isEmpty, selectedModel == profile.model, profile.provider == provider.id,
              profile.baseURL == address else { return }
        effort = metadata?.levels.contains(profile.effort) == true ? profile.effort : "auto"
        connectedID = profile.id
    }

    func open() {
        loadDeviceSpeakers()
        scan()
        guard studio.owner else { selectVoice(); return }
        run { [self] in
            let api = try checkedAPI()
            mobileOffice = studio.usingEmbeddedDevice
            let answer = try await api.setupStatus()
            try Task.checkCancellation()
            status = answer
            if answer.codex.pending { watchLogin() }
        }
    }
    func chatGPT() {
        guard studio.owner else { return }
        if signedIn {
            if let account = scanProviders.first(where:{ $0.provider == "codex" }) {
                chooseScanned(account)
            } else { choose(.codex) }
            return
        }
        run { [self] in
            let api = try checkedAPI()
            if status == nil { status = try await api.setupStatus() }
            guard current, !Task.isCancelled else { return }
            guard status?.codex.available == true else {
                throw StudioError.issue("Use a model API here, or connect an office with ChatGPT sign-in.")
            }
            if signedIn { enterModel(.codex); if !needsPolicy { try await discover() }; return }
            guard status?.codex.method == "none" else {
                throw StudioError.issue("The office host already has another sign-in method. Change it there or choose a model API here.")
            }
            initiatedLogin = true
            let update = try await api.setupStatus(action: "start")
            guard current, !Task.isCancelled else { return }
            status = update
            if signedIn { scan(); enterModel(.codex); if !needsPolicy { try await discover() } }
            else if loginPending { watchLogin() }
            else { issue = update.codex.message?.nonempty ?? "Sign-in didn’t start. Please try again." }
        }
    }
    private func watchLogin() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            do {
                while let self, current && loginPending {
                    try await Task.sleep(for: .seconds(3))
                    let update = try await checkedAPI().setupStatus()
                    try Task.checkCancellation()
                    guard current, page == .account else { return }
                    status = update
                    if signedIn {
                        initiatedLogin = false
                        scan()
                        if !busy { choose(.codex) }
                        return
                    }
                    if !loginPending {
                        initiatedLogin = false
                        issue = update.codex.message?.nonempty ?? "Sign-in ended. You can start again."
                    }
                }
            } catch {
                if let self, current, !Task.isCancelled { issue = explanation(error) }
            }
        }
    }
    func cancelSignIn() {
        watcher?.cancel()
        watcher = nil
        initiatedLogin = false
        run { [self] in
            let refreshed = try await checkedAPI().setupStatus(action:"cancel")
            guard current, !Task.isCancelled else { return }
            status = refreshed
        }
    }
    func cancelLogin() {
        watcher?.cancel()
        watcher = nil
        if initiatedLogin, let api = studio.api, studio.zone == zone, !signedIn {
            Task { _ = try? await api.setupStatus(action: "cancel") }
        }
        initiatedLogin = false
        if loginPending { status = nil }
    }
    func finish() {
        active = false
        scanTask?.cancel()
        operation?.cancel()
        operation = nil
        cancelLogin()
        playback?.stop()
        key = ""
        voiceKey = ""
        status = nil
    }
    func back() {
        guard !busy else { return }
        playback?.stop()
        key = ""
        voiceKey = ""
        issue = nil
        note = nil
        page = .account
        if status == nil { open() }
    }
    func choose(_ method: SetupProvider) {
        guard studio.owner, !busy else { return }
        cancelLogin()
        enterModel(method)
        if !needsPolicy && (method == .codex || method.localService) { loadModels() }
    }
    private func enterModel(_ method: SetupProvider) {
        page = .model
        source = nil
        provider = method
        address = ""
        key = ""
        mode = .choose
        resetModel()
    }
    func resetModel() {
        models = []
        modelID = ""
        manual = ""
        note = nil
        issue = nil
        effort = "auto"
        connectedID = ""
        testedID = ""
        if mode != .saved { mode = .choose }
    }
    func selectExisting(_ id: String) {
        cancelLogin()
        key = ""
        page = .model
        source = nil
        mode = .saved
        resetModel()
        savedID = id
        if saved?.ready == true { connectedID = id }
    }
    func manualEntry(_ enabled: Bool) {
        mode = enabled ? .manual : .choose
        if enabled { manual = modelID }
        effort = "auto"
        clearCheck()
    }
    func clearCheck() {
        note = nil
        connectedID = ""
        testedID = ""
    }
    func selectModel(_ id: String) {
        guard !busy else { return }
        modelID = id
        effort = "auto"
        clearCheck()
        if let existing = source?.exactProfile(studio.state) { reuse(existing) }
        if provider == .ollama && metadata?.source != "model" { loadDetails() }
    }
    func allowHosted() {
        run { [self] in
            _ = try checkedAPI()
            guard await studio.submit(.init(action:"localOnly", enabled:false)) != nil else { return }
            guard current, !Task.isCancelled, !studio.state.localOnly else { return }
            scan()
            if page == .voice {
                voices = try await checkedAPI().voiceSettings()
                if selectedVoiceProvider?.ready == true {
                    if currentGroup?.source == "library", let choice = selectedVoice { voiceSearch = choice.name }
                    try await fetchSpeakers(more:false)
                }
            } else if !requiresKey && (provider == .codex || source?.configured == true || provider.localService) {
                if models.isEmpty || metadata?.levels.isEmpty == true { try await discover() }
            }
        }
    }
    func loadModels() { run { [self] in try await discover() } }
    private func discover() async throws {
        guard !needsPolicy, provider.accepts(address) else { return }
        let list = try await checkedAPI().setupModels(provider.id, address:address, secret:key,profileID:source?.profileID ?? "")
        guard current, !Task.isCancelled else { return }
        models = list
        let existing = savedProfiles.first { $0.provider == provider.id && $0.id == studio.preferredModel }
        let suggested = list.first { $0.id == selectedModel } ?? list.first { $0.id == existing?.model } ?? list.first
        mode = list.isEmpty && provider != .codex ? .manual : .choose
        modelID = suggested?.id ?? ""
        effort = "auto"
        clearCheck()
        if let profile = source?.exactProfile(studio.state) { reuse(profile) }
        if list.isEmpty { issue = "No models were listed. Check this connection or choose another provider." }
        if !modelID.isEmpty && provider == .ollama && metadata?.source != "model" { try await details() }
    }
    func loadDetails() { run { [self] in try await details() } }
    private func details() async throws {
        guard !needsPolicy, !selectedModel.isEmpty else { return }
        let id = selectedModel
        let list = try await checkedAPI().setupModels(provider.id,address:address,secret:key,profileID:source?.profileID ?? "",model:id)
        guard current, !Task.isCancelled, selectedModel == id, let match = list.first(where: { $0.id == id }) else { return }
        if let index = models.firstIndex(where: { $0.id == id }) { models[index] = match }
        else { models.append(match) }
        if !match.levels.contains(effort) { effort = "auto" }
    }
    func test() {
        guard canTest else { return }
        run { [self] in
            _ = try checkedAPI()
            if mode == .saved {
                connectedID = savedID
            } else if connectedID.isEmpty {
                let id = "setup-" + UUID().uuidString.lowercased()
                let model = ModelProfile(id:id, name:metadata?.label ?? selectedModel,
                    provider:provider.id,model:selectedModel,baseURL:address.trimmed,
                    effort:metadata?.levels.contains(effort) == true ? effort : "auto",
                    context:SetupCatalog.Model.contextLimit(metadata?.context, local:!hosted),concurrency:1)
                let action = source?.profileAction(model,key:key)
                    ?? OfficeAction(action:"profile",profile:model,key:provider == .codex ? nil : key.nonempty)
                let reply = await studio.submit(action)
                guard current, !Task.isCancelled, let saved = reply?.id.nonempty else { return }
                connectedID = saved
                key = ""
            }
            guard current, !Task.isCancelled else { return }
            testedID = ""
            let id = connectedID
            let reply = await studio.submit(.init(action:"test", model:id))
            guard current, !Task.isCancelled else { return }
            guard reply != nil, studio.state.profile(id)?.ready == true else {
                await studio.refresh(force:true)
                issue = "This model hasn’t passed the test. Review the connection and try again."
                return
            }
            testedID = id
            note = reply?.text?.nonempty ?? "Model test passed."
        }
    }
    func useModel(_ useInDraft: @escaping @MainActor (String) -> Void) {
        guard let model = effective, model.ready, !needsPolicy else { return }
        run { [self] in
            _ = try checkedAPI()
            guard await studio.submit(.init(action:"defaultModel",model:model.id)) != nil else { return }
            guard current, !Task.isCancelled else { return }
            useInDraft(model.id)
            try await openVoice(preferred:model.id)
        }
    }
}

extension OfficeSetup {
    struct DeviceSpeaker: Identifiable {
        let id: String
        let name: String
        let language: String
    }

    func selectVoice(_ provider:String = "", id:String = "") {
        cancelLogin()
        if !provider.isEmpty { pendingVoice = (provider,id) }
        run { [self] in try await openVoice(preferred:nil) }
    }
    func chooseVoice(_ provider:String, id:String) {
        pendingVoice = (provider,id)
        if provider != voiceProvider { setVoice(provider) }
        if provider == "device" { speaker = id }
        else { voiceID = id }
    }

    private func loadDeviceSpeakers() {
        guard speakers.isEmpty else { return }
        let language = Locale.current.language.languageCode?.identifier ?? ""
        let list = AVSpeechSynthesisVoice.speechVoices()
        speakers = list.map { DeviceSpeaker(id:$0.identifier,name:$0.name,language:$0.language) }
            .sorted { a,b in
                let lhs = a.language.hasPrefix(language)
                let rhs = b.language.hasPrefix(language)
                if lhs != rhs { return lhs }
                return a.name < b.name
            }
        if !speakers.contains(where: { $0.id == speaker }) { speaker = "" }
    }
    private func openVoice(preferred: String?) async throws {
        page = .voice
        voiceKey = ""
        key = ""
        issue = nil
        note = nil
        fast = preferred ?? studio.preferredModel
        loadDeviceSpeakers()
        guard studio.owner else { voiceProvider = "device"; return }
        let settings = try await checkedAPI().voiceSettings()
        guard current, !Task.isCancelled else { return }
        voices = settings
        let currentFast = settings.fast.nonempty ?? studio.preferredModel
        if preferred == nil, savedProfiles.contains(where: { $0.id == currentFast && $0.ready }) { fast = currentFast }
        review = settings.deep
        stt = settings.stt
        let assigned = settings.assignments["director.lead"] ?? settings.voice
        let output = String(assigned.prefix { $0 != ":" })
        if let (provider,id) = pendingVoice, provider == "device" || settings.providers.contains(where: { $0.id == provider }) {
            chooseVoice(provider,id:id)
        } else if preferences.usesOffice(), settings.providers.contains(where: { $0.id == output && $0.ready && $0.tts }) {
            setVoice(output)
        } else { setVoice("device") }
    }
    func setVoice(_ id: String) {
        playback?.stop()
        voiceKey = ""
        voiceSearch = ""
        choices = []
        nextPage = ""
        issue = nil
        voiceIssue = nil
        note = nil
        voiceProvider = id
        let assigned = voices?.assignments["director.lead"] ?? voices?.voice ?? ""
        voiceID = assigned.hasPrefix(id + ":") ? assigned : (id == "local" ? "local:default" : "")
        voiceModel = voices?.options[id]?.model ?? selectedVoiceProvider?.models.first ?? ""
        fillSpeakers()
    }
    private func fillSpeakers() {
        guard let group = currentGroup else { return }
        choices = group.entries
        if group.verified { verifiedVoices.formUnion(choices.map(\.id)) }
        if voiceID.isEmpty && group.verified { voiceID = choices.first?.id ?? "" }
    }
    func configureVoice() {
        guard let secret = voiceKey.nonempty, !needsPolicy, !["device","local"].contains(voiceProvider) else { return }
        voiceKey = ""
        run { [self] in
            let body = try JSONEncoder().encode(["provider":voiceProvider, "key":secret])
            voices = try await checkedAPI().fetch("voice/key", body:body)
            guard current, !Task.isCancelled else { return }
            verifiedVoices = verifiedVoices.filter { !$0.hasPrefix(voiceProvider + ":") }
            nextPage = ""
            if currentGroup?.source == "library", let choice = selectedVoice {
                voiceSearch = choice.name
            }
            note = "Key saved. Checking available voices…"
            try await fetchSpeakers(more:false)
            if usableChoice { note = "Voice list updated." }
            scan()
        }
    }
    func loadSpeakers(more: Bool = false) {
        run { [self] in try await fetchSpeakers(more:more) }
    }
    private func fetchSpeakers(more:Bool) async throws {
        guard !needsPolicy, let provider = selectedVoiceProvider, provider.ready, provider.tts else { return }
        let query = [
            URLQueryItem(name:"provider",value:provider.id),
            URLQueryItem(name:"q",value:voiceSearch.trimmed),
            URLQueryItem(name:"cursor",value:more ? nextPage : "")
        ]
        let result: SpeakerPage = try await checkedAPI().fetch("voice/voices",query:query)
        guard current, !Task.isCancelled else { return }
        var seen = Set<String>()
        choices = ((more ? choices : []) + result.voices).filter {
            $0.provider == provider.id && $0.id.hasPrefix(provider.id + ":") && seen.insert($0.id).inserted
        }
        nextPage = result.next
        verifiedVoices.formUnion(choices.map(\.id))
        if !choices.contains(where: { $0.id == voiceID }) {
            if !voiceID.isEmpty && currentGroup?.source == "library" {
                note = "That voice was not in the account results. Choose an available voice or search by name."
                voiceID = ""
            } else { voiceID = choices.first?.id ?? (provider.id == "local" ? "local:default" : "") }
        }
        if choices.isEmpty { note = "No voices found. Try a different name or language." }
    }
    var hasPreview: Bool { voiceProvider == "device" || voiceProvider == "local" || selectedVoice?.preview == true }
    func preview() {
        guard !needsPolicy, usableChoice else { return }
        run { [self] in
            let player = playback ?? Playback()
            playback = player
            player.stop()
            let text = "I’m ready when you are."
            if voiceProvider == "device" {
                player.deviceVoice = speaker
                _ = player.speak(text, final:true)
            } else {
                var options = voices?.options[voiceProvider] ?? SpeechOptions()
                if !voiceModel.isEmpty { options.model = voiceModel }
                let audio = try await checkedAPI().spoken(.init(voice:voiceID,text:text,
                    preview:voiceProvider != "local" && hasPreview,options:options))
                guard current, !Task.isCancelled else { return }
                try player.play(audio)
            }
        }
    }
    /// Device permissions are explicitly requested. This never creates an
    /// audio tap, starts a recording or submits a turn.
    func checkPermissions() {
        guard !askInProgress else { return }
        playback?.stop()
        run { [self] in
            askInProgress = true
            defer { askInProgress = false }
            voiceHelp = ""
            voiceIssue = nil
            guard await LocalMicrophone.speechPermission() else {
                voiceIssue = "Allow Speech Recognition in Privacy & Security to dictate, or use text."
                return
            }
            guard current, !Task.isCancelled else { return }
            guard await LocalMicrophone.audioPermission() else {
                voiceIssue = "Allow the microphone in Privacy & Security, or use text."
                return
            }
            guard current, !Task.isCancelled else { return }
            guard let recognizer = SFSpeechRecognizer(locale:.current), recognizer.isAvailable,
                  recognizer.supportsOnDeviceRecognition else {
                voiceIssue = "On-device dictation isn’t available for this language. You can still type."
                return
            }
            voiceHelp = "Microphone and speech access allowed."
        }
    }

    func saveVoice(_ done: @escaping @MainActor () -> Void) {
        guard canApplyVoice else { return }
        playback?.stop()
        run { [self] in
            if studio.owner {
                // A new Director assignment intentionally leaves all other
                // agent voices, favorites, models and tuning controls intact.
                var update = SpeechUpdate(fast:fast, deep:review)
                if stt != voices?.stt { update.stt = stt }
                if voiceProvider != "device" {
                    update.agent = "director.lead"
                    update.assigned = voiceID
                    if !voiceModel.isEmpty, voiceModel != voices?.options[voiceProvider]?.model {
                        var options = voices?.options[voiceProvider] ?? SpeechOptions()
                        options.model = voiceModel
                        update.options = [voiceProvider:options]
                    }
                }
                voices = try await checkedAPI().voiceSettings(update)
            }
            guard current, !Task.isCancelled else { return }
            preferences.saveOutput(office:voiceProvider != "device",voice:speaker)
            done()
        }
    }
}
