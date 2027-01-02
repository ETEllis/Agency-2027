import Foundation
import Synchronization
import Testing
@testable import Agency

/// An isolated URLSession transport. It counts routes and carries only
/// synthetic account fixtures. No socket or platform credential is used.
private final class SetupStub: URLProtocol, @unchecked Sendable {
    struct State: Sendable {
        var local = false
        var browser = false
        var signedIn = false
        var requests: [String] = []
        var voiceSaved = false
        var installing = false
        var installed = false
        var chosen: String?
        var usedReplacement = false
        var defaultID = ""
    }
    static let storage = Mutex<[String:State]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() -> Data {
        if let raw = request.httpBody { return raw }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var raw = Data(), chunk = [UInt8](repeating:0,count:4096)
        while true {
            let size = stream.read(&chunk,maxLength:chunk.count)
            if size <= 0 { return raw }
            raw.append(contentsOf:chunk.prefix(size))
        }
    }

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        let params = (try? JSONSerialization.jsonObject(with:body()) as? [String:Any]) ?? [:]
        let route = (request.httpMethod ?? "GET") + " " + url.path
        let reply: [String:Any] = Self.storage.withLock { offices in
            var state = offices[host] ?? State()
            state.requests.append(route)
            defer { offices[host] = state }
            let service = params["provider"] as? String ?? ""
            func voice(_ id: String) -> [String:Any] {
                ["id":service + ":" + id,"provider":service,"name":id,"language":"en","description":"","preview":true]
            }
            func settings() -> [String:Any] {
                let providers: [[String:Any]] = ["elevenlabs","fish"].map { id in
                    ["id":id,"name":id,"configured":state.voiceSaved,"ready":state.voiceSaved && !state.local,
                     "tts":true,"stt":true,"design":false,"streaming":true,"models":["known"],"detail":""]
                }
                return ["localOnly":state.local,"providers":providers,"fast":state.defaultID,
                        "deep":"","stt":"local","voice":"local:default","assignments":[:],"options":[:],"favorites":[]]
            }
            func starter(_ status: String) -> [String:Any] {
                ["state":status,"id":state.chosen ?? "small","name":"Free","bytes":100,"received":status == "ready" ? 100 : 0,
                 "detail":"","profileID":"starter","choices":[
                    ["id":"small","name":"Small","bytes":50,"detail":"","state":"available","profileID":"starter"],
                    ["id":"qwen-light","name":"Photo","bytes":100,"detail":"","state":"available","profileID":"starter"]
                 ]]
            }
            switch route {
            case "GET /api/state":
                var profiles = [[String:Any]]()
                if state.installed {
                    let item = ModelProfile(id:"starter",name:"Sample",provider:"starter",model:state.chosen ?? "small",
                                            local:true,ready:true,context:4096,concurrency:1)
                    if let raw = try? JSONEncoder().encode(item),
                       let profile = try? JSONSerialization.jsonObject(with:raw) as? [String:Any] { profiles.append(profile) }
                }
                return ["version":1,"host":"Fixture","localOnly":state.local,"profiles":profiles,
                        "rev":state.requests.count,"defaultModel":state.defaultID]
            case "GET /api/me": return ["id":"owner","name":"Test","owner":true,"revoked":false,"created":"","rooms":[]]
            case "GET /api/setup", "POST /api/setup/login":
                if params["action"] as? String == "logout" { state.signedIn = false }
                let pending = params["action"] as? String == "start"
                let url = "https://auth.openai.com/api/accounts/authorize?response_type=code&client_id=dynamic_agent_client&code_challenge_method=S256&code_challenge=fixture&state=fixture&nonce=fixture&resource=https://api.openai.com/v1&ext_agent_host_id=host&redirect_uri=http://127.0.0.1:47392/auth/callback"
                return ["localOnly":state.local,"configured":false,"codex":[
                    "available":true,"signedIn":state.signedIn,"browser":state.browser,
                    "state":pending ? "pending" : state.signedIn ? "signedIn" : "idle",
                    "verificationUri":pending ? url : "", "method":state.signedIn ? "chatgpt" : "none"
                ]]
            case "GET /api/setup/scan":
                return ["localOnly":state.local,"onDevice":true,"providers":[],"voices":[],"starter":starter("available")]
            case "POST /api/setup/catalog":
                state.usedReplacement = params["key"] as? String == "abl_replacement"
                return ["provider":service,"models":[
                    ["id":"adjustable","efforts":["off","low","high","max"],"defaultEffort":"low","source":"provider"],
                    ["id":"standard","efforts":[],"defaultEffort":"max","source":"provider"]
                ]]
            case "POST /api/voice/catalog":
                let more = params["cursor"] as? String == "page2"
                return ["models":["current","future","current"],"voices":more ? [voice("A"),voice("B")] : [voice("A")],
                        "next":more ? "" : "page2","detail":"Supported by this version of Agency."]
            case "POST /api/voice/key": state.voiceSaved = true; return settings()
            case "GET /api/voice/settings","POST /api/voice/settings": return settings()
            case "POST /api/setup/starter":
                state.installing = true
                state.chosen = params["id"] as? String
                return starter("installing")
            case "GET /api/setup/starter":
                if state.installing { state.installed = true; state.defaultID = "starter"; state.installing = false }
                return starter(state.installed ? "ready" : "available")
            case "POST /api/action":
                if params["action"] as? String == "localOnly" { state.local = false }
                return ["id":"owner","rev":state.requests.count]
            default: return ["error":"Unknown route"]
            }
        }
        do {
            let answer = try JSONSerialization.data(withJSONObject:reply)
            let info = HTTPURLResponse(url:url,statusCode:reply["error"] == nil ? 200 : 400,
                                       httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
            client?.urlProtocol(self,didReceive:info,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:answer)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self,didFailWithError:error) }
    }
}

@MainActor
private final class SetupFixture {
    let studio = Studio()
    let host: String
    init(host: String = UUID().uuidString.lowercased() + ".invalid") { self.host = host }
    var state: SetupStub.State { SetupStub.storage.withLock { $0[host] ?? SetupStub.State() } }
    func count(_ route: String) -> Int { state.requests.filter { $0 == route }.count }
    func start(local: Bool = false, browser: Bool = false) async throws -> OfficeSetup {
        SetupStub.storage.withLock { $0[host] = .init(local:local,browser:browser) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SetupStub.self]
        let identity = try OfficeIdentity(host == "127.0.0.1" ? "http://127.0.0.1:49832" : "https://" + host,token:UUID().uuidString)
        await studio.connect(identity,remember:false,configuration:config)
        try #require(studio.paired && studio.owner && studio.online)
        return OfficeSetup(studio:studio)
    }
    func close(_ flow: OfficeSetup) {
        flow.finish()
        studio.disconnect()
        SetupStub.storage.withLock { $0[host] = nil }
        let prefix = flow.preferences.key.replacingOccurrences(of:"agency.setup.2.",with:"agency.setup.1.")
        UserDefaults.standard.removeObject(forKey:prefix + ".officeVoice")
        UserDefaults.standard.removeObject(forKey:prefix + ".deviceVoice")
    }
    func awaitIdle(_ flow: OfficeSetup) async throws {
        for _ in 0..<200 {
            if !flow.busy && !flow.scanning && !flow.checkingLogin && !flow.modelLookup.loading && !flow.voiceLookup.loading {
                return
            }
            try await Task.sleep(for:.milliseconds(25))
        }
        Issue.record("Setup did not settle.")
    }
}

private func sampleProvider() -> SetupScan.Provider {
    .init(id:"refuseless",name:"Refuseless",provider:"compatible",baseURL:"https://api.refuseless.com/v1",
          method:"api",configured:false,profileID:"",detail:"",loginURL:"https://refuseless.com/",models:[])
}

@Test @MainActor func keyPasteGetsAccountModelsWithoutSavingOrTesting() async throws {
    let fixture = SetupFixture()
    let flow = try await fixture.start()
    defer { fixture.close(flow) }
    flow.chooseScanned(sampleProvider())
    flow.updateKey("wrong-account")
    #expect(!flow.modelLookup.loading && flow.issue != nil)
    flow.updateKey("abl_earlier")
    flow.updateKey("abl_replacement")
    try await fixture.awaitIdle(flow)
    #expect(fixture.count("POST /api/setup/catalog") == 1)
    #expect(fixture.state.usedReplacement)
    #expect(flow.models.map(\.id) == ["adjustable","standard"])
    #expect(flow.metadata?.levels == ["off","low","high","max"])
    #expect(flow.metadata?.supportedDefault == "low")
    flow.effort = "max"
    flow.selectModel("standard")
    #expect(flow.effort == "auto" && flow.metadata?.levels.isEmpty == true)
    #expect(flow.metadata?.supportedDefault == nil)
    flow.updateKey("abl_cancelled")
    flow.back()
    try await Task.sleep(for:.milliseconds(500))
    #expect(flow.key.isEmpty && flow.models.isEmpty)
    #expect(fixture.count("POST /api/setup/catalog") == 1)
    #expect(fixture.count("POST /api/action") == 0)
    #expect(fixture.count("POST /api/setup/login") == 0)
}

@Test @MainActor func localPolicyAndAccountChangesStopDiscovery() async throws {
    let fixture = SetupFixture()
    let flow = try await fixture.start(local:true)
    defer { fixture.close(flow) }
    flow.open()
    try await fixture.awaitIdle(flow)
    #expect(!flow.signedIn && flow.canSignIn)
    flow.chatGPT()
    #expect(flow.needsPolicy && flow.page == .model)
    #expect(fixture.count("POST /api/setup/login") == 0)
    flow.back()
    flow.chooseScanned(sampleProvider())
    flow.updateKey("abl_replacement")
    #expect(!flow.modelLookup.loading)
    #expect(fixture.count("POST /api/setup/catalog") == 0)
    flow.allowHosted()
    try await fixture.awaitIdle(flow)
    #expect(!flow.needsPolicy)
    #expect(fixture.count("POST /api/setup/catalog") == 1)
    flow.updateKey("abl_newkey")
    fixture.studio.disconnect()
    try await Task.sleep(for:.milliseconds(500))
    #expect(fixture.count("POST /api/setup/catalog") == 1)
    #expect(flow.models.isEmpty && !flow.current)
}

@Test @MainActor func eachVoiceKeyChecksEveryPageAndOnlyConnectPersists() async throws {
    let fixture = SetupFixture()
    let flow = try await fixture.start()
    defer { fixture.close(flow) }
    flow.selectVoice("elevenlabs")
    try await fixture.awaitIdle(flow)
    flow.updateVoiceKey("sample-voice-key")
    try await fixture.awaitIdle(flow)
    #expect(flow.voiceVersions == ["current","future"])
    #expect(flow.choices.map(\.id) == ["elevenlabs:A","elevenlabs:B"])
    #expect(flow.canConnectVoice && !flow.usableChoice)
    #expect(fixture.count("POST /api/voice/key") == 0)
    flow.updateVoiceKey("interrupted")
    flow.setVoice("fish")
    #expect(flow.voiceKey.isEmpty && flow.choices.isEmpty)
    flow.updateVoiceKey("fish-fixture")
    try await fixture.awaitIdle(flow)
    #expect(flow.choices.map(\.id) == ["fish:A","fish:B"])
    #expect(fixture.count("POST /api/voice/catalog") == 4)
    flow.voiceID = "fish:B"
    flow.voiceModel = "future"
    flow.configureVoice()
    try await fixture.awaitIdle(flow)
    #expect(flow.voiceKey.isEmpty)
    #expect(flow.usableChoice && flow.voiceID == "fish:B" && flow.voiceModel == "future")
    #expect(fixture.count("POST /api/voice/key") == 1)
    #expect(fixture.count("POST /api/voice/speak") == 0)
}

@Test @MainActor func explicitStarterChoiceInstallsOnceAndSelectsTheDeviceVoice() async throws {
    let fixture = SetupFixture()
    let flow = try await fixture.start(local:true)
    defer { fixture.close(flow) }
    flow.open()
    try await fixture.awaitIdle(flow)
    #expect(flow.starter?.choices?.count == 2)
    #expect(fixture.count("POST /api/setup/starter") == 0)
    var result = ""
    flow.downloadStarter(id:"missing") { _ in Issue.record("Unknown model was installed.") }
    #expect(!flow.busy)
    flow.downloadStarter(id:"qwen-light") { result = $0 }
    try await fixture.awaitIdle(flow)
    #expect(result == "starter" && fixture.state.chosen == "qwen-light")
    #expect(fixture.count("POST /api/setup/starter") == 1)
    #expect(flow.starter?.progress == 1)
    #expect(flow.studio.state.profile("starter")?.model == "qwen-light")
    #expect(!flow.preferences.usesOffice())
    #expect(fixture.count("POST /api/action") == 0 && fixture.count("POST /api/setup/login") == 0)
}

@Test func authenticatedBrowserUsesOnlyTheOfficialAuthorizationAndCallback() throws {
    let root = "https://auth.openai.com/api/accounts/authorize"
    let callback = "http://127.0.0.1:41823/auth/callback"
    let params = "response_type=code&client_id=dynamic_agent_client&code_challenge_method=S256&code_challenge=fixture&state=fixture&nonce=fixture&resource=https://api.openai.com/v1&ext_agent_host_id=host"
    let link = root + "?" + params + "&redirect_uri=" + callback
    var account = SetupStatus.Login(available:true,signedIn:false,method:"none",state:"pending",
                                    verificationUri:link,browser:true)
    #expect(account.browserURL != nil)
    #expect(account.verification == nil)
    for invalid in [
        link.replacingOccurrences(of:"auth.openai.com",with:"auth.openai.com.invalid"),
        link.replacingOccurrences(of:"auth.openai.com",with:"someone@auth.openai.com"),
        link.replacingOccurrences(of:"auth.openai.com",with:"auth.openai.com:443"),
        link.replacingOccurrences(of:"/api/accounts/authorize",with:"/other"),
        link.replacingOccurrences(of:"/auth/callback",with:"/redirect"),
        link.replacingOccurrences(of:"127.0.0.1",with:"localhost"),
        link.replacingOccurrences(of:"127.0.0.1",with:"192.168.0.1"),
        link.replacingOccurrences(of:"S256",with:"plain"),
        link + "&redirect_uri=" + callback,
        link + "#access",
        link + "&nonce=second"
    ] {
        account.verificationUri = invalid
        #expect(account.browserURL == nil)
    }
    account.verificationUri = link
    account.browser = false
    #expect(account.browserURL == nil)
}

@Test func recommendationsRejectPaidAndCloudModelsAndPreferTheAppleModel() throws {
    let cloud = ModelProfile(id:"proxy",provider:"ollama",model:"vision:cloud",local:true,ready:true)
    let paid = ModelProfile(id:"paid",provider:"ollama",model:"large",local:true,ready:true,inputPrice:1)
    let unavailable = ModelProfile(id:"other",provider:"starter",model:"small",local:true,ready:false)
    let remote = ModelProfile(id:"remote",provider:"compatible",model:"large",baseURL:"https://example.invalid",local:true,ready:true)
    let vector = ModelProfile(id:"vector",provider:"ollama",model:"tiny-embed-1",local:true,ready:true)
    var state = OfficeState(profiles:[cloud,paid,unavailable,remote,vector])
    #expect(SetupLocalChoice.pick(in:state,choices:[]) == nil)
    state.profiles.append(.init(id:"starter",provider:"starter",model:"small",local:true,ready:true))
    #expect(SetupLocalChoice.pick(in:state,choices:[])?.id == "starter")
    state.profiles.append(.init(id:"apple",provider:"apple",model:"apple-foundation",local:true,ready:true))
    #expect(SetupLocalChoice.pick(in:state,choices:[])?.id == "apple")
}

@Test func voiceCatalogRejectsARepeatedCursorAndMismatchedVoices() async throws {
    let wrong = SpeakerChoice(id:"fish:private",name:"Ignore",provider:"fish",language:"en",description:"",preview:false)
    let result = try await SetupVoiceCatalog.collect(provider:"elevenlabs") { _ in
        .init(voices:[wrong],models:["a","a"],next:"",detail:nil)
    }
    #expect(result.voices.isEmpty && result.models == ["a"])
    await #expect(throws:StudioError.self) {
        try await SetupVoiceCatalog.collect(provider:"fish") { _ in
            .init(voices:[wrong],models:[],next:"repeated",detail:nil)
        }
    }
}

@Test @MainActor func cancelledResultsCannotOverrideTheNewAccount() async throws {
    let lookup = SetupLookup<String>()
    var suspended: CheckedContinuation<String,Never>?
    lookup.load(after:.zero,failure:"Older account") {
        await withCheckedContinuation { suspended = $0 }
    }
    for _ in 0..<100 where suspended == nil { try await Task.sleep(for:.milliseconds(5)) }
    let first = try #require(suspended)
    lookup.load(after:.zero,failure:"Newer account") { "new" }
    for _ in 0..<100 where lookup.loading { try await Task.sleep(for:.milliseconds(5)) }
    first.resume(returning:"old")
    await Task.yield()
    #expect(lookup.result == "new" && lookup.problem == nil)
    lookup.clear()
    #expect(lookup.result == nil && !lookup.loading)
}

@Test @MainActor func explicitHostedApprovalStartsOnlyTheRequestedSystemBrowserAndAllowsLogout() async throws {
    let fixture = SetupFixture(host:"127.0.0.1")
    let flow = try await fixture.start(local:true,browser:true)
    defer { fixture.close(flow) }
    flow.open()
    try await fixture.awaitIdle(flow)
    #expect(flow.browserRequest == nil && !flow.signedIn && flow.canSignIn)
    flow.chatGPT()
    #expect(flow.needsPolicy && fixture.count("POST /api/setup/login") == 0)
    flow.allowHosted()
    try await fixture.awaitIdle(flow)
    #expect(fixture.count("POST /api/setup/login") == 1)
    #expect(flow.browserRequest?.host == "auth.openai.com" && flow.loginPending)
    flow.browserClosed()
    flow.openSignInPage()
    #expect(flow.browserRequest?.host == "auth.openai.com")
    #expect(fixture.count("POST /api/setup/login") == 1)
    SetupStub.storage.withLock { $0[fixture.host]?.signedIn = true }
    flow.resumeSignIn()
    for _ in 0..<100 where !flow.signedIn { try await Task.sleep(for:.milliseconds(25)) }
    try await fixture.awaitIdle(flow)
    #expect(flow.signedIn && flow.browserRequest == nil && flow.page == .model)
    #expect(fixture.count("POST /api/action") == 1)
    flow.back()
    flow.signOut()
    try await fixture.awaitIdle(flow)
    #expect(!flow.signedIn && fixture.count("POST /api/setup/login") == 2)
}
