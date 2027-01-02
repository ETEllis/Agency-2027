import Foundation
import Observation
#if os(macOS)
import AppKit
#endif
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
    func shouldExplainChatGPT(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey:key + ".chatGPTPlanExplained")
    }
    func acknowledgeChatGPT(_ defaults: UserDefaults = .standard) {
        defaults.set(true,forKey:key + ".chatGPTPlanExplained")
    }
    func usesOffice(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: voiceKey + ".officeVoice") }
    func speaker(_ defaults: UserDefaults = .standard) -> String { defaults.string(forKey: voiceKey + ".deviceVoice") ?? "" }
}

struct SetupStatus: Decodable, Sendable {
    struct Login: Decodable, Sendable {
        let available, signedIn: Bool
        let method, state: String
        var message, verificationUri, userCode: String?
        var browser: Bool?

        var browserURL: URL? {
            guard browser == true, state == "pending", userCode?.nonempty == nil,
                  let raw = verificationUri, let parts = URLComponents(string:raw),
                  parts.scheme == "https", parts.host == "auth.openai.com", parts.port == nil,
                  parts.user == nil, parts.password == nil, parts.fragment == nil,
                  parts.percentEncodedPath == "/api/accounts/authorize",
                  let params = parts.queryItems else { return nil }
            func one(_ name: String) -> String? {
                let values = params.filter { $0.name == name }
                guard values.count == 1 else { return nil }
                return values.first?.value?.nonempty
            }
            guard let client = one("client_id"), client == "dynamic_agent_client" || client.hasPrefix("oaiapp_"),
                  one("response_type") == "code", one("code_challenge_method") == "S256",
                  one("state") != nil, one("nonce") != nil, one("ext_agent_host_id") != nil,
                  one("code_challenge") != nil, one("resource") == "https://api.openai.com/v1" else { return nil }
            let destinations = params.filter { $0.name == "redirect_uri" }
            guard destinations.count == 1, let target = destinations.first?.value,
                  let callback = URLComponents(string:target),
                  let port = callback.port, (1...65535).contains(port),
                  target == "http://127.0.0.1:\(port)/auth/callback" else { return nil }
            return parts.url
        }

        var pending: Bool { state == "starting" || state == "pending" }
        var eligible: Bool { available && signedIn && method == "chatgpt" }
        var verification: URL? {
            guard browser != true, state == "pending", let raw = verificationUri,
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
            switch level {
            case "none", "off": return "Off"
            case "xhigh": return "Extra high"
            default: return level.capitalized
            }
        }
        static func contextLimit(_ advertised:Int?, local:Bool) -> Int {
            guard let advertised, advertised > 0 else { return local ? 4096 : 0 }
            return min(local ? 4096 : 4_000_000,advertised)
        }
        var levels: [String] {
            var seen: Set<String> = ["", "auto", "default", "inherit", "unsupported"]
            return efforts.map { $0.trimmed.lowercased() }.filter { seen.insert($0).inserted }
        }
        var supportedDefault: String? {
            guard let value = defaultEffort?.trimmed.lowercased(), levels.contains(value) else { return nil }
            return value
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
        var live: Bool?
        var connection: SetupProvider? { SetupProvider(rawValue:provider) }
        var local: Bool { connection?.isHosted(baseURL) == false }
        var trustedDestination: Bool {
            if id == "refuseless" { return name == "Refuseless" && provider == "compatible" && baseURL == "https://api.refuseless.com/v1" }
            return true
        }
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
    var starter: SetupStarter?

    func providers(onDevice:Bool, browser:Bool = false) -> [Provider] {
        var seen = Set<String>()
        return (providers ?? []).filter { p in
            guard let type = p.connection, type.accepts(p.baseURL), p.trustedDestination, !p.id.isEmpty,
                  !onDevice || type.builtIn || (!p.local && (type != .codex || browser)) else { return false }
            if type.builtIn && (p.id != p.profileID || p.method != "local" || !p.configured || p.live != true) { return false }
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
        return (voices ?? []).filter { group in
            if onDevice && group.id == "local" && !group.entries.contains(where:{ $0.id.hasPrefix("local:agency-") }) {
                return false
            }
            return seen.insert(group.id).inserted
        }
    }
    static func accountURL(_ raw: String?) -> URL? {
        guard let raw, let parts = URLComponents(string:raw), parts.scheme == "https",
              let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.query == nil, parts.fragment == nil,
              ["platform.openai.com","console.anthropic.com","platform.claude.com","aistudio.google.com",
               "openrouter.ai","platform.deepseek.com","console.groq.com","console.mistral.ai","console.x.ai",
               "api.together.ai","platform.kimi.ai","fireworks.ai","platform.minimax.io","z.ai",
               "modelstudio.console.alibabacloud.com","elevenlabs.io","fish.audio","refuseless.com","www.refuseless.com"].contains(host) else { return nil }
        return parts.url
    }
}

enum SetupProvider: String, Identifiable, CaseIterable, Sendable {
    case codex, responses, openai, anthropic, gemini, openrouter, compatible, ollama, lmstudio, mlx, apple, starter
    var id: String { rawValue }
    var name: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .starter: "Downloaded model"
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
    var builtIn: Bool { self == .apple || self == .starter }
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
        if address.trimmed.isEmpty { return !localService && !builtIn }
        let name = URLComponents(string: address.trimmed)?.host?.lowercased() ?? ""
        return !["localhost","127.0.0.1","[::1]","::1"].contains(name)
    }
    func keyWarning(_ secret: String, address: String, directoryID: String? = nil) -> String? {
        if secret.utf8.count > 8192 || secret.contains(where: { $0.isNewline || $0 == "\0" }) {
            return "Paste a single key without extra lines."
        }
        if secret.hasPrefix("abl_") && (self != .compatible || address != "https://api.refuseless.com/v1" ||
                directoryID != "refuseless") {
            return "That looks like a Refuseless key. Choose Refuseless to use it."
        }
        if directoryID == "refuseless" && !secret.hasPrefix("abl_") {
            return "Use a Refuseless key for this account."
        }
        return nil
    }
    func accepts(_ address: String) -> Bool {
        if builtIn { return address.isEmpty }
        guard !address.trimmed.isEmpty else { return self != .compatible }
        guard let parts = URLComponents(string: address.trimmed), parts.host?.nonempty != nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return false }
        return parts.scheme == "https" || (parts.scheme == "http" && !isHosted(address))
    }
}

/// Status and byte counts come from the same office that will run the model.
/// Reading the status never authorizes an installation.
struct SetupStarter: Decodable, Sendable, Equatable {
    struct Choice: Decodable, Sendable, Equatable, Identifiable {
        let id, name, detail, state, profileID: String
        let bytes: Int64
        var size: String? { bytes > 0 ? ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) : nil }
        var usable: Bool { ["ready","installed","available"].contains(state) }
    }
    var id: String?
    var choices: [Choice]?
    let state, name: String
    let bytes, received: Int64
    let detail, profileID: String

    var canInstall: Bool { state == "available" || state == "failed" || state == "installed" }
    var installing: Bool { state == "installing" }
    var size: String? { bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : nil }
    var progress: Double? {
        guard bytes > 0 else { return nil }
        return min(1, max(0, Double(received) / Double(bytes)))
    }
}

/// Keep a key only in its secure field and in the request being made. A new
/// edit, provider, office, or screen invalidates even a non-cooperative reply.
@MainActor @Observable
final class SetupLookup<Value: Sendable> {
    private(set) var loading = false
    private(set) var result: Value?
    private(set) var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()

    func clear() {
        revision = UUID()
        task?.cancel()
        task = nil
        result = nil
        problem = nil
        loading = false
    }

    func load(after delay: Duration = .milliseconds(400), failure: String,
              fetch: @escaping @MainActor () async throws -> Value,
              apply: @escaping @MainActor (Value) -> Void = { _ in }) {
        clear()
        loading = true
        let token = revision
        task = Task { [weak self] in
            defer {
                if let self, self.revision == token {
                    self.loading = false
                    self.task = nil
                }
            }
            do {
                if delay > .zero { try await Task.sleep(for: delay) }
                try Task.checkCancellation()
                let value = try await fetch()
                guard let self, self.revision == token, !Task.isCancelled else { return }
                self.result = value
                apply(value)
            } catch {
                guard let self, self.revision == token, !Task.isCancelled, !(error is CancellationError) else { return }
                // A provider's error can contain user input.
                self.problem = failure
            }
        }
    }
}

struct SetupVoiceCatalog: Sendable {
    struct Page: Decodable, Sendable {
        let voices: [SpeakerChoice]?
        let models: [String]?
        let next: String?
        let detail: String?
    }

    let voices: [SpeakerChoice]
    let models: [String]
    var detail: String?

    static func supports(_ id: String) -> Bool { ["elevenlabs","fish","openai"].contains(id) }

    /// Account libraries can be larger than one page. Only a complete answer
    /// replaces the previous library. Never turn a repeated cursor into a loop.
    static func collect(provider: String, page: (String) async throws -> Page) async throws -> Self {
        guard supports(provider) else { throw StudioError.issue("Choose a voice service.") }
        var voices: [SpeakerChoice] = [], models: [String] = []
        var voiceIDs = Set<String>(), modelIDs = Set<String>(), cursors = Set<String>()
        var cursor = ""
        var detail: String?
        repeat {
            try Task.checkCancellation()
            guard cursors.insert(cursor).inserted else {
                throw StudioError.issue("The voice list didn’t finish loading.")
            }
            let batch = try await page(cursor)
            detail = detail ?? batch.detail?.nonempty
            for choice in batch.voices ?? [] where choice.provider == provider
                && choice.id.hasPrefix(provider + ":") && choice.id.count > provider.count + 1
                && !choice.name.trimmed.isEmpty && voiceIDs.insert(choice.id).inserted {
                voices.append(choice)
            }
            for version in batch.models ?? [] where !version.trimmed.isEmpty && modelIDs.insert(version).inserted {
                models.append(version)
            }
            cursor = batch.next ?? ""
        } while !cursor.isEmpty
        try Task.checkCancellation()
        return Self(voices:voices,models:models,detail:detail)
    }
}

extension StudioAPI {
    func starter(install: Bool = false, id: String? = nil) async throws -> SetupStarter {
        var body: Data?
        if install {
            body = try id.map { try JSONEncoder().encode(["id":$0]) } ?? Data("{}".utf8)
        }
        return try await fetch("setup/starter", body:body)
    }

    func voiceCatalog(provider: String, secret: String) async throws -> SetupVoiceCatalog {
        try await SetupVoiceCatalog.collect(provider:provider) { cursor in
            var values = ["provider":provider, "key":secret.trimmed]
            if !cursor.isEmpty { values["cursor"] = cursor }
            let payload = try JSONEncoder().encode(values)
            let (bytes, _) = try await data(request("voice/catalog",body:payload))
            try Self.checkCatalog(bytes, secret:secret)
            return try JSONDecoder().decode(SetupVoiceCatalog.Page.self, from:bytes)
        }
    }

    /// Treat an echoed credential as an invalid catalog, even in metadata.
    private static func checkCatalog(_ bytes: Data, secret: String) throws {
        if let value = secret.nonempty, bytes.range(of:Data(value.utf8)) != nil {
            throw StudioError.issue("The provider returned an invalid list.")
        }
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
        try Self.checkCatalog(raw,secret:provider == "codex" ? "" : secret)
        let catalog = try JSONDecoder().decode(SetupCatalog.self,from:raw)
        guard catalog.provider == provider else { throw StudioError.issue("The model list came from a different provider.") }
        return catalog.choices
    }
}

/// Only a free local text model is eligible for the shortcut. The list of
/// installed models is discovery, so a new profile still needs a local check.
enum SetupLocalChoice: Sendable {
    case ready(ModelProfile)
    case discovered(SetupScan.Choice)

    var label: String {
        switch self {
        case .ready(let item): item.name.nonempty ?? item.model
        case .discovered(let item): item.model.label
        }
    }
    var id: String {
        switch self {
        case .ready(let item): item.id
        case .discovered(let item): item.id
        }
    }

    static func localText(_ name: String) -> Bool {
        let name = name.lowercased()
        return !name.isEmpty && !["embed","rerank","whisper","text-to-speech","stable-diffusion",":cloud","@cloud","-cloud"]
            .contains(where:name.contains)
    }

    static func permitted(_ item: ModelProfile) -> Bool {
        guard item.local, item.ready, item.inputPrice == 0, item.outputPrice == 0,
              !item.id.isEmpty, localText(item.model) else { return false }
        if item.provider == "starter" { return item.baseURL.isEmpty }
        if item.provider == "apple" { return item.id == "apple" && item.model == "apple-foundation" && item.baseURL.isEmpty }
        guard let kind = SetupProvider(rawValue:item.provider), kind != .codex,
              kind.accepts(item.baseURL), !kind.isHosted(item.baseURL, model:item.model) else { return false }
        return true
    }

    static func pick(in state: OfficeState, choices: [SetupScan.Choice], excluding rejected: Set<String> = []) -> Self? {
        let ready = state.available.filter { permitted($0) && !rejected.contains($0.id) }
        if let match = ready.first(where:{ $0.id == "apple" })
            ?? ready.first(where:{ $0.id == state.defaultModel })
            ?? ready.first(where:{ $0.id == "starter" }) ?? ready.first(where:{ $0.id == "local" }) ?? ready.first {
            return .ready(match)
        }
        for option in choices {
            let source = option.provider
            guard source.local, source.method == "local", source.configured, source.live != false,
                  source.connection?.localService == true, localText(option.model.id), !rejected.contains(option.id) else { continue }
            let previouslyTried = state.profiles.contains { item in
                item.provider == source.provider && item.baseURL == source.baseURL && item.model == option.model.id
                    && (item.inputPrice != 0 || item.outputPrice != 0 || rejected.contains(item.id))
            }
            if !previouslyTried { return .discovered(option) }
        }
        return nil
    }
}

extension Studio {
    var setupPreferences: SetupPreferences {
        SetupPreferences(origin: usingEmbeddedDevice ? "on-device" : address, device: device.id,
            pin: api?.identity.fingerprint ?? "",
            configured: owner && state.available.contains {
                $0.id == state.defaultModel && $0.ready && (!usingNativeOffice || $0.provider != "apple")
            })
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
    private(set) var checkingLogin = false
    private(set) var starter: SetupStarter?
    private(set) var startingDownload = false
    private(set) var pausingDownload = false
    @ObservationIgnored private var pauseRequest: Task<Void,Never>?
    private(set) var starterIssue: String?
    private(set) var browserRequest: URL?
    private(set) var hasChatGPTApp = false
    private(set) var rejectedLocalIDs = Set<String>()
    let modelLookup = SetupLookup<[SetupCatalog.Model]>()
    let voiceLookup = SetupLookup<SetupVoiceCatalog>()
    @ObservationIgnored private var accountTask: Task<Void,Never>?
    @ObservationIgnored private var starterTask: Task<Void,Never>?
    @ObservationIgnored private var starterRevision = UUID()
    private(set) var scanIssue: String?
    private var inventory: SetupScan?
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
    private(set) var key = ""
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
    private(set) var voiceKey = ""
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
        guard current, studio.owner, studio.canSubmit, !needsPolicy, !busy, !modelLookup.loading else { return false }
        if mode == .saved { return saved != nil }
        if let secret = key.nonempty, provider.keyWarning(secret,address:address,directoryID:source?.id) != nil { return false }
        return (!requiresKey || !key.trimmed.isEmpty || !connectedID.isEmpty) && provider.accepts(address) && !selectedModel.isEmpty && (provider != .codex || signedIn)
    }
    var selectedVoiceProvider: SpeechProvider? { voices?.providers.first { $0.id == voiceProvider } }
    var selectedVoice: SpeakerChoice? { choices.first { $0.id == voiceID } }
    var localHandsFree: Bool {
        let voiceLocal = voiceProvider == "device" || voiceProvider == "local"
        return voiceLocal && VoiceTurn.canAutomate(fast:fast,deep:review,in:studio.state)
    }
    var canApplyVoice: Bool {
        guard !busy, current, !needsPolicy, !voiceLookup.loading, voiceKey.trimmed.isEmpty else { return false }
        if !studio.owner { return voiceProvider == "device" }
        guard voices != nil, studio.canSubmit, savedProfiles.contains(where: { $0.id == fast && $0.ready }),
              review.isEmpty || savedProfiles.contains(where: { $0.id == review && $0.ready }) else { return false }
        if voiceProvider == "device" { return true }
        guard usableChoice, let provider = selectedVoiceProvider, provider.ready, provider.tts,
              voiceID.hasPrefix(provider.id + ":"), !voiceID.isEmpty else { return false }
        return voiceVersions.isEmpty || voiceVersions.contains(voiceModel)
    }

    var recommendation: SetupLocalChoice? {
        SetupLocalChoice.pick(in:studio.state, choices:scannedModels, excluding:rejectedLocalIDs)
    }

    private func receiveStarter(_ value: SetupStarter) {
        starter = value
        starterIssue = nil
    }

    /// Follow an installation begun elsewhere or before a relaunch. This
    /// read-only path never makes a selection on behalf of the user.
    func checkStarter() {
        guard studio.owner, current, !startingDownload, let api = studio.api else { return }
        starterTask?.cancel()
        starterRevision = UUID()
        starterTask = Task { [weak self] in
            do {
                while let self, self.current {
                    let next = try await api.starter()
                    guard self.current, !Task.isCancelled else { return }
                    self.receiveStarter(next)
                    if next.state == "ready" && self.studio.state.profile(next.profileID)?.ready != true {
                        await self.studio.refresh(force:true)
                    }
                    if !next.installing { return }
                    try await Task.sleep(for:.seconds(1))
                }
            } catch {
                guard let self, self.current, !Task.isCancelled else { return }
                if self.starter?.installing == true {
                    self.starterIssue = "Can’t check the download right now. Reconnect to see its progress."
                }
            }
        }
    }

    func pauseDownload() {
        guard current, studio.owner, let api = studio.api, !pausingDownload, starter?.installing == true else { return }
        pausingDownload = true
        pauseRequest = Task { [weak self] in
            defer { self?.pausingDownload = false }
            do {
                let body = try JSONEncoder().encode(["action":"cancel"])
                let status: SetupStarter = try await api.fetch("setup/starter",body:body)
                guard let self, self.current, !Task.isCancelled else { return }
                if !self.startingDownload {
                    self.receiveStarter(status)
                    self.checkStarter()
                }
            } catch {
                guard let self, self.current, !Task.isCancelled else { return }
                self.starterIssue = "Couldn’t pause the download. Check the connection and try again."
            }
        }
    }

    func downloadStarter(id: String? = nil, _ done: @escaping @MainActor (String) -> Void) {
        guard current, !busy, studio.owner, studio.canSubmit, let catalog = starter, !catalog.installing else { return }
        let selected = catalog.choices?.first { $0.id == id && $0.usable }
        guard id == nil ? catalog.canInstall : selected != nil else { return }
        let requested = id ?? catalog.id
        cancelLogin()
        starterTask?.cancel()
        starterRevision = UUID()
        starterIssue = nil
        startingDownload = true
        run { [self] in
            defer { startingDownload = false }
            let api = try checkedAPI()
            let profileID: String
            do {
                var update = try await api.starter(install:true,id:id)
                while current && !Task.isCancelled {
                    receiveStarter(update)
                    guard requested == nil || update.id == requested else {
                        starterIssue = "Another download is in progress. Check again when it finishes."
                        return
                    }
                    guard update.installing else { break }
                    try await Task.sleep(for:.seconds(1))
                    update = try await checkedAPI().starter()
                }
                profileID = update.profileID
                guard current, !Task.isCancelled, update.state == "ready", !profileID.isEmpty,
                      selected?.profileID.nonempty == nil || selected?.profileID == profileID else {
                    if current && !Task.isCancelled && update.state != "failed" && update.state != "unavailable" {
                        starterIssue = "The download hasn’t finished. Check its progress and try again."
                    }
                    return
                }
            } catch {
                guard current, !Task.isCancelled else { return }
                starterIssue = "The connection was interrupted. Check progress before trying again."
                return
            }
            await studio.refresh(force:true)
            guard current, !Task.isCancelled, let profile = studio.state.profile(profileID),
                  profile.provider == "starter", requested == nil || profile.model == requested,
                  SetupLocalChoice.permitted(profile) else {
                throw StudioError.issue("The model finished downloading. Refresh to check that it’s ready.")
            }
            try await openLocally(profile, done:done)
        }
    }

    func startLocal(_ choice: SetupLocalChoice, done: @escaping @MainActor (String) -> Void) {
        guard current, studio.owner, studio.canSubmit, !busy else { return }
        if case .discovered = choice, recommendation?.id != choice.id { return }
        cancelLogin()
        run { [self] in
            _ = try checkedAPI()
            switch choice {
            case .ready(let known):
                guard let profile = studio.state.profile(known.id), profile == known else { return }
                try await openLocally(profile, done:done)
            case .discovered(let found):
                guard found.provider.connection?.localService == true, found.provider.local,
                      SetupLocalChoice.localText(found.model.id) else { return }
                let profile = ModelProfile(id:"setup-" + UUID().uuidString.lowercased(), name:found.model.label,
                    provider:found.provider.provider, model:found.model.id, baseURL:found.provider.baseURL,
                    effort:"auto", context:SetupCatalog.Model.contextLimit(found.model.context,local:true), concurrency:1)
                guard let id = await studio.submit(found.provider.profileAction(profile,key:nil))?.id.nonempty,
                      current, !Task.isCancelled, let pending = studio.state.profile(id), pending.local,
                      pending.inputPrice == 0, pending.outputPrice == 0, pending.provider == profile.provider,
                      pending.baseURL == profile.baseURL, pending.model == profile.model else { return }
                guard await studio.submit(.init(action:"test",model:id)) != nil, current, !Task.isCancelled,
                      let connected = studio.state.profile(id), SetupLocalChoice.permitted(connected) else {
                    rejectedLocalIDs.insert(found.id)
                    issue = "That model couldn’t reply. Try another model or download the free one."
                    return
                }
                try await openLocally(connected,done:done)
            }
        }
    }

    private func openLocally(_ profile: ModelProfile, done: @MainActor (String) -> Void) async throws {
        guard SetupLocalChoice.permitted(profile), current, !Task.isCancelled else { return }
        if studio.state.defaultModel != profile.id {
            guard await studio.submit(.init(action:"defaultModel",model:profile.id)) != nil else { return }
        }
        guard current, !Task.isCancelled, studio.state.defaultModel == profile.id,
              let currentProfile = studio.state.profile(profile.id), SetupLocalChoice.permitted(currentProfile) else {
            throw StudioError.issue("The connection changed. Refresh to choose an available model.")
        }
        let api = try checkedAPI()
        // The single-model path must not silently keep a paid review model.
        // Leave other agent assignments, voice services and keys untouched.
        let settings = try await api.voiceSettings()
        guard current, !Task.isCancelled else { return }
        if settings.fast != profile.id || !settings.deep.isEmpty {
            _ = try await api.voiceSettings(SpeechUpdate(fast:profile.id, deep:""))
        }
        guard current, !Task.isCancelled else { return }
        preferences.saveOutput(office:false,voice:speaker)
        done(profile.id)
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
        case StudioError.server: "Couldn’t connect. Check the account and try again."
        case StudioError.issue(let reason): reason
        default: "Something interrupted setup. Please try again."
        }
    }
    var modelCount: Int {
        let missing = savedProfiles.filter { profile in
            profile.ready && !scannedModels.contains(where: { item in
                item.provider.provider == profile.provider && item.provider.baseURL == profile.baseURL && item.model.id == profile.model
            })
        }
        return scannedModels.count + missing.count
    }
    var inventorySummary: String {
        let count = modelCount
        let models = count == 0 ? "" : (count == 1 ? "1 model · " : "\(count) models · ")
        return models + (voiceCount == 1 ? "1 voice" : "\(voiceCount) voices")
    }
    var voiceCount: Int { speakers.count + voiceGroups.reduce(0) { $0 + $1.entries.count } }
    var currentGroup: SetupScan.VoiceGroup? { voiceGroups.first { $0.id == voiceProvider } }
    var selectedAccount: SetupScan.Provider? { source }
    var requiresKey: Bool {
        if let source { return source.method == "api" && !source.configured }
        return provider != .codex && !provider.localService && provider != .compatible
    }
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
        if voiceProvider == "device" { return true }
        if voiceProvider == "local" {
            return selectedVoiceProvider?.ready == true && (voiceID == "local:default" || selectedVoice?.provider == "local")
        }
        return voiceKey.trimmed.isEmpty && selectedVoiceProvider?.ready == true && verifiedVoices.contains(voiceID)
    }

    /// Fetch once on appearance, and after an explicit authorization change.
    /// Slow provider discovery does not block pairing or local choices.
    func scan() {
        guard studio.owner, current, let api = studio.api else { return }
        scanTask?.cancel()
        scanning = true
        scanIssue = nil
        let revision = starterRevision
        scanTask = Task { [weak self] in
            do {
                let result: SetupScan = try await api.fetch("setup/scan")
                guard let self, !Task.isCancelled, self.current else { return }
                self.mobileOffice = self.studio.usingEmbeddedDevice || result.onDevice == true
                if let starter = result.starter, revision == self.starterRevision, self.starter == nil {
                    self.receiveStarter(starter)
                    if starter.installing { self.checkStarter() }
                }
                self.inventory = result
                self.refreshProviders()
                self.voiceGroups = result.groups(onDevice:self.mobileOffice)
                self.scanning = false
                if self.page == .voice && self.voiceProvider != "device" && !self.busy && self.voiceKey.isEmpty && !self.voiceLookup.loading && self.voiceLookup.result == nil {
                    self.fillSpeakers()
                }
            } catch {
                guard let self, !Task.isCancelled, self.current else { return }
                self.scanning = false
                self.scanIssue = "Some connections couldn’t be checked. Scan again or add one manually."
            }
        }
    }

    private func refreshProviders() {
        guard let inventory else { return }
        scanProviders = inventory.providers(onDevice:mobileOffice, browser:status?.codex.browser == true)
        scannedModels = scanProviders.flatMap { item in item.entries.map { .init(provider:item, model:$0) } }
    }

    func chooseScanned(_ target:SetupScan.Provider, selected:String? = nil) {
        guard !busy, studio.owner, target.trustedDestination, let kind = target.connection, kind.accepts(target.baseURL) else { return }
        if kind == .codex && !signedIn { chatGPT(); return }
        if kind.builtIn {
            guard let profile = target.exactProfile(studio.state), profile.ready, profile.local else {
                issue = "That model isn’t available. Refresh the list and try again."
                return
            }
            selectExisting(profile.id)
            return
        }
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
            if models.isEmpty || target.live == false { loadModels() }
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
        guard current, !busy else { return }
        loadDeviceSpeakers()
        guard studio.owner, let api = studio.api else { selectVoice(); return }
        #if os(macOS)
        hasChatGPTApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.openai.chat") != nil
        #endif
        checkStarter()
        scan()
        accountTask?.cancel()
        checkingLogin = true
        accountTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.checkingLogin = false } }
            do {
                let answer = try await api.setupStatus()
                guard let self, self.current, !Task.isCancelled else { return }
                self.status = answer
                self.refreshProviders()
                if answer.codex.pending && self.page == .account { self.watchLogin() }
            } catch {
                guard let self, self.current, !Task.isCancelled, self.page == .account else { return }
                self.scanIssue = "Couldn’t check ChatGPT. You can still start locally."
            }
        }
        if studio.deviceModelIssue != nil {
            Task { [weak self] in await self?.studio.refreshDeviceModel() }
        }
    }

    var browserSignIn: Bool {
        status?.codex.browser == true && studio.api?.identity.origin.host == "127.0.0.1"
    }
    var canSignIn: Bool {
        guard let login = status?.codex, login.available else { return false }
        if login.eligible { return true }
        if login.browser == true && !browserSignIn { return false }
        return login.method == "none"
    }
    var canLogOut: Bool { browserSignIn && signedIn }

    func chatGPT() {
        guard studio.owner, current, !busy, canSignIn else { return }
        if signedIn {
            if let account = scanProviders.first(where:{ $0.provider == "codex" }) {
                chooseScanned(account)
            } else { choose(.codex) }
            return
        }
        if studio.state.localOnly {
            enterModel(.codex)
            return
        }
        run { [self] in try await startSignIn() }
    }

    private func startSignIn() async throws {
        guard current, canSignIn, !studio.state.localOnly, status?.codex.method == "none", !signedIn else { return }
        page = .account
        initiatedLogin = true
        let update = try await checkedAPI().setupStatus(action:"start")
        guard current, !Task.isCancelled else { return }
        status = update
        if signedIn {
            initiatedLogin = false
            scan()
            enterModel(.codex)
            if !needsPolicy { try await discover() }
        } else if loginPending {
            openSignInPage()
            watchLogin()
        } else {
            initiatedLogin = false
            issue = "Sign-in didn’t start. Please try again."
        }
    }

    func openSignInPage() {
        guard current, browserSignIn, loginPending else { return }
        guard let url = status?.codex.browserURL else {
            if status?.codex.state == "pending" { issue = "The sign-in link couldn’t be verified. Cancel and try again." }
            return
        }
        browserRequest = url
    }
    func browserClosed() { browserRequest = nil }
    func resumeSignIn() {
        guard current, page == .account, loginPending, !busy else { return }
        watchLogin(immediately:true)
    }
    private func watchLogin(immediately: Bool = false) {
        watcher?.cancel()
        watcher = Task { [weak self] in
            do {
                var first = immediately
                while let self, current && loginPending {
                    if !first { try await Task.sleep(for:.milliseconds(1500)) }
                    first = false
                    let update = try await checkedAPI().setupStatus()
                    try Task.checkCancellation()
                    guard current, page == .account else { return }
                    let awaitingPage = status?.codex.state == "starting" && initiatedLogin
                    status = update
                    if awaitingPage && loginPending { openSignInPage() }
                    if signedIn {
                        browserClosed()
                        initiatedLogin = false
                        scan()
                        if !busy { choose(.codex) }
                        return
                    }
                    if !loginPending {
                        browserClosed()
                        initiatedLogin = false
                        issue = "Sign-in ended. You can start again."
                    }
                }
            } catch {
                if let self, current, !Task.isCancelled {
                    issue = "Couldn’t check sign-in. Reopen the page or try again."
                }
            }
        }
    }
    func signOut() {
        guard canLogOut else { return }
        run { [self] in
            let update = try await checkedAPI().setupStatus(action:"logout")
            guard current, !Task.isCancelled else { return }
            status = update
            note = update.codex.message?.contains("revocation") == true
                ? "Signed out here. Check ChatGPT Settings to confirm access was removed."
                : "Signed out of ChatGPT in this office."
            inventory = nil
            scanProviders.removeAll { $0.provider == "codex" }
            scannedModels.removeAll { $0.provider.provider == "codex" }
            scan()
            await studio.refresh(force:true)
        }
    }
    func cancelSignIn() {
        browserClosed()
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
        browserClosed()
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
        accountTask?.cancel()
        starterTask?.cancel()
        pauseRequest?.cancel()
        modelLookup.clear()
        voiceLookup.clear()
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
        modelLookup.clear()
        voiceLookup.clear()
        pendingVoice = nil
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
        modelLookup.clear()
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
        modelLookup.clear()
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
    func updateAddress(_ next: String) {
        guard next != address else { return }
        address = next
        key = ""
        resetModel()
    }
    func updateKey(_ next: String) {
        guard next != key, provider != .codex, current else { return }
        key = next
        resetModel()
        guard let secret = key.nonempty, !needsPolicy, provider.accepts(address) else { return }
        if let warning = provider.keyWarning(secret, address:address, directoryID:source?.id) {
            issue = warning
            return
        }
        let server = address, kind = provider.id
        modelLookup.load(failure:"Couldn’t load models. Check the key and try again.") { [weak self] in
            guard let self, self.page == .model, !self.needsPolicy else { throw CancellationError() }
            let list = try await self.checkedAPI().setupModels(kind,address:server,secret:secret)
            guard self.current, !self.needsPolicy, self.key.trimmed == secret, self.address == server,
                  self.provider.id == kind, self.page == .model else { throw CancellationError() }
            return list
        } apply: { [weak self] list in
            guard let self else { return }
            self.applyModels(list)
            if self.provider == .ollama && !self.modelID.isEmpty && self.metadata?.source != "model" { self.loadDetails() }
        }
    }

    func allowHosted() {
        run { [self] in
            _ = try checkedAPI()
            guard await studio.submit(.init(action:"localOnly", enabled:false)) != nil else { return }
            guard current, !Task.isCancelled, !studio.state.localOnly else { return }
            scan()
            if page == .voice {
                voices = try await checkedAPI().voiceSettings()
                if hasVoiceCatalog {
                    lookupVoices()
                } else if selectedVoiceProvider?.ready == true {
                    try await fetchSpeakers(more:false)
                }
            } else if provider == .codex && !signedIn {
                try await startSignIn()
            } else if !requiresKey && mode != .saved && (provider == .codex || source?.configured == true || provider.localService) {
                try await discover()
            } else if !key.trimmed.isEmpty {
                try await discover()
            }
        }
    }
    func loadModels() {
        modelLookup.clear()
        run { [self] in try await discover() }
    }
    private func discover() async throws {
        guard !needsPolicy, provider.accepts(address), !requiresKey || key.nonempty != nil else { return }
        if let secret = key.nonempty, let warning = provider.keyWarning(secret,address:address,directoryID:source?.id) {
            issue = warning
            return
        }
        let list = try await checkedAPI().setupModels(provider.id, address:address, secret:key,profileID:source?.profileID ?? "")
        guard current, !Task.isCancelled, !needsPolicy else { return }
        applyModels(list)
        if !modelID.isEmpty && provider == .ollama && metadata?.source != "model" { try await details() }
    }
    private func applyModels(_ list: [SetupCatalog.Model]) {
        models = list
        let existing = savedProfiles.first { $0.provider == provider.id && $0.id == studio.preferredModel }
        let suggested = list.first { $0.id == selectedModel } ?? list.first { $0.id == existing?.model } ?? list.first
        mode = .choose
        modelID = suggested?.id ?? ""
        effort = "auto"
        clearCheck()
        if let profile = source?.exactProfile(studio.state) { reuse(profile) }
        if list.isEmpty { issue = "No models were listed. Check this connection or choose another provider." }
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
        if provider != voiceProvider || choices.isEmpty { setVoice(provider) }
        if provider == "device" { speaker = id }
        else if !id.isEmpty { voiceID = id }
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
        modelLookup.clear()
        voiceLookup.clear()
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
        voiceLookup.clear()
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
        if id == "local" { lookupLocalVoices() }
        else { lookupVoices() }
    }
    private func lookupLocalVoices() {
        guard current, page == .voice, voiceProvider == "local",
              let service = selectedVoiceProvider, service.ready && service.tts else { return }
        voiceLookup.load(after:.zero,failure:"Couldn’t read your office voices. Try again.") { [weak self] in
            guard let self, self.current, self.voiceProvider == "local" else { throw CancellationError() }
            let result: SpeakerPage = try await self.checkedAPI().fetch("voice/voices",
                query:[URLQueryItem(name:"provider",value:"local")])
            guard self.current, self.page == .voice, self.voiceProvider == "local" else { throw CancellationError() }
            var ids = Set<String>()
            return SetupVoiceCatalog(voices:result.voices.filter {
                $0.provider == "local" && $0.id.hasPrefix("local:") && ids.insert($0.id).inserted
            },models:service.models)
        } apply: { [weak self] list in
            guard let self else { return }
            self.applyVoiceCatalog(list,connected:true)
            if self.voiceID.isEmpty { self.voiceID = "local:default" }
        }
    }
    private func fillSpeakers() {
        guard let group = currentGroup else { return }
        choices = group.entries
        if group.verified { verifiedVoices.formUnion(choices.map(\.id)) }
        if group.verified && (voiceID.isEmpty || (group.id == "local" && !choices.contains(where:{ $0.id == voiceID }))) {
            voiceID = choices.first?.id ?? ""
        }
    }
    var voiceVersions: [String] {
        voiceLookup.result?.models ?? selectedVoiceProvider?.models ?? []
    }
    var hasVoiceCatalog: Bool { SetupVoiceCatalog.supports(voiceProvider) }
    var canConnectVoice: Bool {
        guard !needsPolicy, !voiceLookup.loading, let secret = voiceKey.nonempty,
              !secret.hasPrefix("abl_"), secret.utf8.count <= 8192,
              !secret.contains(where:{ $0.isNewline || $0 == "\0" }) else { return false }
        return !hasVoiceCatalog || voiceLookup.result != nil
    }
    var matchingVoices: [SpeakerChoice] {
        guard let filter = voiceSearch.nonempty else { return choices }
        return choices.filter { $0.name.localizedStandardContains(filter) || $0.language.localizedStandardContains(filter) }
    }

    func updateVoiceKey(_ next: String) {
        guard current, !busy, page == .voice, next != voiceKey else { return }
        voiceLookup.clear()
        voiceKey = next
        voiceSearch = ""
        note = nil
        voiceIssue = nil
        voiceID = ""
        voiceModel = ""
        choices = []
        nextPage = ""
        verifiedVoices = verifiedVoices.filter { !$0.hasPrefix(voiceProvider + ":") }
        if let entered = next.nonempty, entered.hasPrefix("abl_") {
            voiceIssue = "That looks like a Refuseless key. Choose Refuseless under model accounts."
            return
        }
        if next.nonempty == nil {
            fillSpeakers()
            voiceModel = voices?.options[voiceProvider]?.model ?? selectedVoiceProvider?.models.first ?? ""
        }
        lookupVoices(debounce:true)
    }
    func lookupVoices(debounce: Bool = false) {
        let provider = voiceProvider, secret = voiceKey.trimmed
        guard current, page == .voice, !needsPolicy, hasVoiceCatalog, !secret.hasPrefix("abl_"),
              secret.utf8.count <= 8192, !secret.contains(where:{ $0.isNewline || $0 == "\0" }),
              !secret.isEmpty || selectedVoiceProvider?.ready == true else { return }
        voiceLookup.load(after:debounce ? .milliseconds(400) : .zero,
            failure:"Couldn’t load this voice library. Check the key and try again.") { [weak self] in
                guard let self, self.current, !self.needsPolicy else { throw CancellationError() }
                let list = try await self.checkedAPI().voiceCatalog(provider:provider,secret:secret)
                guard self.current, self.page == .voice, !self.needsPolicy, self.voiceProvider == provider,
                      self.voiceKey.trimmed == secret else { throw CancellationError() }
                return list
            } apply: { [weak self] list in
                guard let self else { return }
                self.applyVoiceCatalog(list,connected:self.voiceKey.trimmed.isEmpty)
            }
    }
    private func applyVoiceCatalog(_ list: SetupVoiceCatalog, connected: Bool) {
        choices = list.voices
        nextPage = ""
        verifiedVoices = verifiedVoices.filter { !$0.hasPrefix(voiceProvider + ":") }
        if connected { verifiedVoices.formUnion(choices.map(\.id)) }
        if !choices.contains(where:{ $0.id == voiceID }) { voiceID = choices.first?.id ?? "" }
        if !list.models.contains(voiceModel) {
            let saved = voices?.options[voiceProvider]?.model ?? ""
            voiceModel = list.models.contains(saved) ? saved : list.models.first ?? ""
        }
    }
    func configureVoice() {
        guard let secret = voiceKey.nonempty, canConnectVoice, !["device","local"].contains(voiceProvider) else { return }
        run { [self] in
            let body = try JSONEncoder().encode(["provider":voiceProvider, "key":secret])
            let answer: SpeechSettings = try await checkedAPI().fetch("voice/key", body:body)
            guard current, !Task.isCancelled else { return }
            voices = answer
            voiceKey = ""
            if let list = voiceLookup.result {
                applyVoiceCatalog(list, connected:true)
                lookupVoices()
            } else {
                verifiedVoices = verifiedVoices.filter { !$0.hasPrefix(voiceProvider + ":") }
                try await fetchSpeakers(more:false)
            }
            note = "Voice account connected."
            scan()
        }
    }
    func loadSpeakers(more: Bool = false) {
        if voiceProvider == "local" { lookupLocalVoices(); return }
        if hasVoiceCatalog { lookupVoices(); return }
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
