import Foundation
import Testing
@testable import Agency

@Test func setupReceiptsBelongToOneOfficeAndDevice() throws {
    let suite = "agency.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName:suite))
    defer { defaults.removePersistentDomain(forName:suite) }
    let first = SetupPreferences(origin:"https://office.invalid",device:"member",pin:"one")
    let other = SetupPreferences(origin:"https://office.invalid",device:"other",pin:"one")
    let replacement = SetupPreferences(origin:"https://office.invalid",device:"member",pin:"two")
    #expect(first.shouldOffer(defaults))
    first.end(.later,in:defaults)
    #expect(!first.shouldOffer(defaults))
    #expect(other.shouldOffer(defaults))
    #expect(replacement.shouldOffer(defaults))
    first.end(.complete,in:defaults)
    first.saveOutput(office:true,voice:"system.test",in:defaults)
    let next = SetupPreferences(origin:"https://office.invalid",device:"member",pin:"one")
    #expect(!next.shouldOffer(defaults))
    #expect(next.usesOffice(defaults))
    #expect(next.speaker(defaults) == "system.test")
    #expect(other.speaker(defaults).isEmpty)
    #expect(!first.key.contains("office.invalid"))
}

@Test func setupHonorsOnlyAvailableReasoningChoices() throws {
    let payload = Data(#"{"provider":"codex","models":[{"id":"long","name":"Long context","efforts":["low","high","max","ultra","high"],"defaultEffort":"high","context":250000,"source":"provider"},{"id":"long"},{"id":"automatic","efforts":null},{"id":"toggle","efforts":["none","high"]}]}"#.utf8)
    let result = try JSONDecoder().decode(SetupCatalog.self,from:payload)
    #expect(result.choices.map(\.id) == ["long","automatic","toggle"])
    #expect(result.choices[0].levels == ["low","high","max","ultra"])
    #expect(result.choices[1].levels.isEmpty)
    #expect(result.choices[2].levelLabel("none",provider:"ollama") == "Off")
    #expect(result.choices[2].levelLabel("high",provider:"ollama") == "On")
    #expect(result.choices[2].levelLabel("high",provider:"codex") == "High")
    #expect(SetupCatalog.Model.contextLimit(result.choices[0].context,local:true) == 4096)
    #expect(SetupCatalog.Model.contextLimit(1024,local:true) == 1024)
    #expect(SetupCatalog.Model.contextLimit(nil,local:true) == 4096)
    #expect(SetupCatalog.Model.contextLimit(250000,local:false) == 250000)
}

@Test func draftsUseTheReadyDefaultWithoutLeakingHostedProfiles() throws {
    let local = ModelProfile(id:"local",provider:"ollama",model:"nearby",local:true,ready:true)
    var provider = ModelProfile(id:"cloud",provider:"responses",model:"test",local:false,ready:true)
    var office = OfficeState()
    office.profiles = [local, provider]
    office.defaultModel = provider.id
    #expect(office.preferredProfile(owner:true)?.id == "cloud")
    #expect(office.preferredProfile(owner:false)?.id == "local")
    office.localOnly = true
    #expect(office.preferredProfile(owner:true)?.id == "local")
    office.localOnly = false
    provider.ready = false
    office.profiles = [local,provider]
    #expect(office.preferredProfile(owner:true)?.id == "local")
    let old = Data(#"{"version":1,"host":"old","localOnly":false,"rev":1}"#.utf8)
    let decoded = try JSONDecoder().decode(OfficeState.self,from:old)
    #expect(decoded.defaultModel == nil)
}

@Test func setupDoesNotConfuseHostedAndLoopbackDestinations() {
    let custom = SetupProvider.compatible
    #expect(!custom.accepts(""))
    #expect(custom.accepts("http://127.0.0.1:1234/v1"))
    #expect(!custom.isHosted("http://127.0.0.1:1234/v1"))
    #expect(custom.isHosted("https://example.invalid/v1"))
    #expect(!custom.accepts("http://example.invalid/v1"))
    #expect(!custom.accepts("https://user:secret@example.invalid"))
    #expect(!custom.accepts("https://example.invalid/?token=private"))
    #expect(!SetupProvider.ollama.isHosted("",model:"local"))
    #expect(SetupProvider.ollama.isHosted("",model:"remote:cloud"))
    #expect(SetupProvider.codex.isHosted(""))
}

@Test func loginHandlesMissingAndUnauthenticatedAccounts() throws {
    let body = Data(#"{"codex":{"available":true,"signedIn":false,"method":"none","state":"pending","verificationUri":"https://auth.openai.com/codex/device","userCode":"EXAMPLE"},"localOnly":true,"configured":false,"defaultModel":"local"}"#.utf8)
    let status = try JSONDecoder().decode(SetupStatus.self,from:body)
    #expect(!status.codex.eligible)
    #expect(status.codex.pending)
    #expect(status.codex.verification?.host() == "auth.openai.com")
    for raw in ["http://auth.openai.com/codex/device", "https://auth.openai.com.invalid/codex/device",
                "https://user@auth.openai.com/codex/device", "https://auth.openai.com:8443/codex/device",
                "https://auth.openai.com/other","https://auth.openai.com/codex/device?token=surprise"] {
        var login = status.codex
        login.verificationUri = raw
        #expect(login.verification == nil)
    }
    let other = SetupStatus.Login(available:true,signedIn:true,method:"apikey",state:"signedIn")
    #expect(!other.eligible)
}

private func invitationText(origin:String = "https://192.168.1.2:45291",pin:String = String(repeating:"a",count:64),
                            ticket:String = String(repeating:"b",count:43)) throws -> String {
    let data = try JSONEncoder().encode(["origin":origin,"ticket":ticket,"pin":pin])
    let fragment = data.base64EncodedString().replacingOccurrences(of:"+",with:"-")
        .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    return "agency://connect#" + fragment
}

@Test func linkInvitationBindsAPrivateEndpointAndFingerprint() throws {
    let text = try invitationText()
    let invite = try #require(OfficeInvitation.parse(text))
    #expect(invite.origin == "https://192.168.1.2:45291")
    for raw in ["https://10.1.2.3:7463","https://172.16.0.1:443","https://172.31.2.1:65535",
                "https://100.64.0.1:7463","https://100.127.250.9:7480"] {
        let encoded = try invitationText(origin:raw)
        #expect(OfficeInvitation.parse(encoded)?.origin == raw)
    }
    for raw in ["http://192.168.1.2:443","https://127.0.0.1:443","https://172.32.0.3:999",
                "https://192.168.1.2:4/","https://10.0.0.2:443?next=other","https://10.0.0.2",
                "https://user@10.0.0.2:443","https://10.0.0.2.example.com:443","https://10.0.0.2:0",
                "https://10.00.0.1:845","https://10.1.2.3:65536","https://[fe80::1]:99"] {
        let encoded = try invitationText(origin:raw)
        #expect(OfficeInvitation.parse(encoded) == nil)
    }
    let badPin = try invitationText(pin:String(repeating:"g",count:64))
    let badTicket = try invitationText(ticket:String(repeating:"-",count:42))
    #expect(OfficeInvitation.parse(badPin) == nil)
    #expect(OfficeInvitation.parse(badTicket) == nil)
    #expect(OfficeInvitation.parse(text + "?x") == nil)
    #expect(OfficeInvitation.parse(text.replacingOccurrences(of:"connect#",with:"connect/other#")) == nil)
}

@Test @MainActor func invitationDeepLinksOnlyStageAConfirmation() throws {
    let router = OfficeLinks()
    let link = try invitationText()
    let url = try #require(URL(string:link))
    #expect(router.handle(url))
    #expect(router.request?.incoming == link)
    let other = try #require(URL(string:"agency://team/director"))
    #expect(!router.handle(other))
    #expect(router.request?.incoming == link)
}

@Test func catalogRequestKeepsAccountsSeparateAndSecretsOutOfURLs() throws {
    let owner = try OfficeIdentity("https://office.invalid",token:UUID().uuidString)
    let api = StudioAPI(owner)
    let probe = UUID().uuidString
    let external = "https://inference.invalid/v1"
    let login = try api.catalogRequest("codex",address:external,secret:probe)
    let apiKey = try api.catalogRequest("compatible",address:external,secret:probe,model:"supported")
    for request in [login,apiKey] {
        #expect(request.url?.absoluteString == "https://office.invalid/api/setup/catalog")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer " + owner.token)
    }
    let loginBody = try #require(login.httpBody)
    let signedIn = try JSONDecoder().decode([String:String].self,from:loginBody)
    #expect(signedIn["key"] == "" && signedIn["baseURL"] == "")
    let body = try #require(apiKey.httpBody)
    let decoded = try JSONDecoder().decode([String:String].self,from:body)
    #expect(decoded["baseURL"] == external && decoded["key"] == probe && decoded["model"] == "supported")
}

@Test func scanListsProfilesWithoutCarryingCredentialsAcrossEndpoints() throws {
    let provider = SetupScan.Provider(id:"groq",name:"Groq",provider:"compatible",
        baseURL:"https://api.groq.com/openai/v1",method:"api",configured:true,
        profileID:"saved",detail:"",loginURL:"https://console.groq.com/keys",
        models:[.init(id:"one"),.init(id:"two"),.init(id:"two")])
    let local = SetupScan.Provider(id:"ollama",name:"Ollama",provider:"ollama",
        baseURL:"http://127.0.0.1:11434",method:"local",configured:true,
        profileID:"local",detail:"",loginURL:"",models:[.init(id:"one")])
    let scan = SetupScan(providers:[local,provider],voices:[],localOnly:true)
    #expect(scan.choices(onDevice:false).count == 3)
    #expect(scan.choices(onDevice:true).map(\.model.id) == ["one","two"])
    var profile = ModelProfile(id:"saved",provider:"compatible",model:"one",baseURL:provider.baseURL)
    let state = OfficeState(profiles:[profile])
    #expect(provider.exactProfile(state) == profile)
    profile.id = "copy"
    profile.model = "two"
    let request = provider.profileAction(profile,key:nil)
    #expect(request.id == "saved" && request.profile?.id == "copy" && request.key == nil)
    #expect(provider.profileAction(profile,key:UUID().uuidString).id == nil)
    profile.baseURL = "https://other.invalid"
    #expect(provider.profileAction(profile,key:"").id == nil)
    #expect(provider.exactProfile(OfficeState(profiles:[profile])) == nil)
}

@Test func scanTreatsImportedVoicesAsChoicesOnly() throws {
    let voice = SpeakerChoice(id:"elevenlabs:example",name:"Example",provider:"elevenlabs",
        language:"en",description:"",preview:false)
    let group = SetupScan.VoiceGroup(id:"elevenlabs",name:"ElevenLabs",configured:true,ready:true,
        models:["speech"],voices:[voice,voice],source:"library",detail:"",loginURL:"")
    #expect(group.entries.count == 1)
    #expect(!group.verified)
    #expect(SetupScan.accountURL("https://elevenlabs.io/app/developers/api-keys") != nil)
    #expect(SetupScan.accountURL("https://console.groq.com/keys") != nil)
    #expect(SetupScan.accountURL("https://console.groq.com.invalid/keys") == nil)
    #expect(SetupScan.accountURL("https://secret@elevenlabs.io/settings") == nil)
    #expect(SetupScan.accountURL("http://elevenlabs.io/settings") == nil)
}

@Test func scanReceiptReopensOnceAfterManualSetupAndRespectsReadyOffice() throws {
    let suite = "agency.tests.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName:suite))
    defer { store.removePersistentDomain(forName:suite) }
    let current = SetupPreferences(origin:"on-device",device:"local")
    let previous = current.key.replacingOccurrences(of:"agency.setup.2.",with:"agency.setup.1.")
    store.set("later",forKey:previous)
    store.set("example",forKey:previous+".deviceVoice")
    #expect(previous != current.key)
    #expect(current.shouldOffer(store))
    #expect(current.speaker(store) == "example")
    let ready = SetupPreferences(origin:"on-device",device:"local",configured:true)
    #expect(!ready.shouldOffer(store))
    current.end(.later,in:store)
    #expect(!current.shouldOffer(store))
}

@Test @MainActor func publicInvitationsOnlyStageExactHTTPSOriginsWithOneUseFragments() throws {
    let ticket = String(repeating:"A",count:43)
    let raw = "https://desk.example.org/#pair=" + ticket
    let invitation = try #require(OfficeInvitation.parse(raw))
    #expect(invitation.usesPublicTLS && invitation.pin.isEmpty)
    #expect(invitation.origin == "https://desk.example.org")
    #expect(invitation.ticket == ticket)
    let links = OfficeLinks()
    #expect(links.handle(try #require(URL(string:raw))))
    #expect(links.request?.incoming == raw)
    for unsafe in [
        "http://desk.example.org/", "https://user:pass@desk.example.org/", "https://desk.example.org:8080/",
        "https://desk.example.org/path/", "https://desk.example.org/?next=elsewhere",
        "https://127.0.0.1/", "https://100.70.1.1/", "https://[::1]/","https://desk.local/",
        "https://localhost/", "https://desk.example.org./", "https://desk..example.org/", "https://desk.example.org//"
    ] {
        #expect(OfficeInvitation.parse(unsafe + "#pair=" + ticket) == nil)
    }
    #expect(OfficeInvitation.parse(raw + "&provider=test") == nil)
    #expect(OfficeInvitation.parse(raw + "x") == nil)
    #expect(OfficeInvitation.parse("https://desk.example.org/?pair=" + ticket) == nil)
    #expect(OfficeInvitation.parse("https://desk.example.org/#pair=" + String(repeating:"%",count:43)) == nil)
}
