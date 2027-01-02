import CryptoKit
import Foundation
import Testing
@testable import Agency

private func bodyForApple(_ message: String = "Reply with one short greeting.") throws -> Data {
    try JSONSerialization.data(withJSONObject:[
        "model":"apple-foundation", "stream":true, "max_tokens":96,
        "messages":[["role":"system","content":"Answer briefly."],["role":"user","content":message]]
    ])
}

private func signedAppleRequest(_ registration: AppleModelBridge.Registration,
                                body: Data, nonceByte: UInt8) throws -> URLRequest {
    let target = try #require(URL(string:"http://127.0.0.1:\(registration.port)/chat/completions"))
    let base = registration.key.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
    let key = try #require(Data(base64Encoded:base+"="))
    let nonce = AppleModelBridge.encoded(Data(repeating:nonceByte,count:16))
    let tag = HMAC<SHA256>.authenticationCode(for:Data((nonce + "\n").utf8) + body,using:SymmetricKey(data:key))
    var request = URLRequest(url:target)
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue("application/json",forHTTPHeaderField:"Content-Type")
    request.setValue("Bearer " + nonce + "." + AppleModelBridge.encoded(Data(tag)),forHTTPHeaderField:"Authorization")
    request.timeoutInterval = 8
    return request
}

private func sendToBridge(_ request: URLRequest) async throws -> (Int,String) {
    let session = URLSession(configuration:.ephemeral)
    defer { session.invalidateAndCancel() }
    let (response,metadata) = try await session.data(for:request)
    return ((metadata as? HTTPURLResponse)?.statusCode ?? 0, String(decoding:response,as:UTF8.self))
}

@Test @MainActor func appleBridgeOnlyAcceptsOneSignedRequestForEachNonce() async throws {
    let bridge = AppleModelBridge { prompt,_ in
        #expect(prompt.model == "apple-foundation")
        return .init(text:"Hello.",input:3,output:2)
    }
    let registration = try await bridge.start(context:4096)
    defer { bridge.stop() }
    #expect(bridge.running)
    #expect(registration.port > 0)
    #expect(registration.key.count == 43)
    let request = try signedAppleRequest(registration,body:bodyForApple(),nonceByte:1)
    var tampered = request
    tampered.httpBody = try bodyForApple("A different prompt.")
    let bad = try await sendToBridge(tampered)
    #expect(bad.0 == 401)
    var browser = request
    browser.setValue("http://127.0.0.1",forHTTPHeaderField:"Origin")
    let originated = try await sendToBridge(browser)
    #expect(originated.0 == 400)
    var other = request
    other.url = other.url?.appendingPathComponent("other")
    let wrongRoute = try await sendToBridge(other)
    #expect(wrongRoute.0 == 400)
    let first = try await sendToBridge(request)
    #expect(first.0 == 200)
    #expect(first.1.contains("Hello."))
    #expect(first.1.contains("data: [DONE]"))
    let replay = try await sendToBridge(request)
    #expect(replay.0 == 401)
    let next = try await bridge.start(context:4096)
    var stale = request
    stale.url = URL(string:"http://127.0.0.1:\(next.port)/chat/completions")
    let wrongOffice = try await sendToBridge(stale)
    #expect(wrongOffice.0 == 401)
    bridge.stop()
    #expect(!bridge.running)
}

@Test @MainActor func foundationModelNeverRegistersOnALinkedHost() async throws {
    let remote = StudioAPI(try OfficeIdentity("https://agency.invalid",token:UUID().uuidString))
    let registration = AppleModelBridge.Registration(port:54321,key:UUID().uuidString,context:4096)
    await #expect(throws:AppleModelBridge.Failure.self) { try await remote.registerAppleModel(registration) }
}

@Test @MainActor func liveAppleFoundationWhenRequested() async throws {
    guard ProcessInfo.processInfo.environment["AGENCY_VERIFY_FOUNDATION"] == "1" else { return }
    let status = AppleModelBridge.Availability.current
    print("SystemLanguageModel availability \(status)")
    guard status == .ready else { return }
    let bridge = AppleModelBridge()
    let registration = try await bridge.start(context:AppleModelBridge.contextSize)
    defer { bridge.stop() }
    var request = try signedAppleRequest(registration,body:bodyForApple(),nonceByte:22)
    request.timeoutInterval = 90
    let (code,stream) = try await sendToBridge(request)
    #expect(code == 200)
    #expect(stream.contains("data: [DONE]"))
    let line = try #require(stream.split(separator:"\n").first)
    let object = try JSONSerialization.jsonObject(with:Data(line.dropFirst(6).utf8)) as? [String:Any]
    let choices = try #require(object?["choices"] as? [[String:Any]])
    let output = choices.first?["delta"] as? [String:String]
    #expect(output?["content"]?.nonempty != nil)
    print("SystemLanguageModel returned a local reply of \(output?["content"]?.count ?? 0) characters through the authenticated bridge.")
}

var testStorageRoot: URL {
    if let path = ProcessInfo.processInfo.environment["AGENCY_TEST_STORAGE"] {
        return URL(fileURLWithPath:path,isDirectory:true)
    }
    return FileManager.default.temporaryDirectory
}

#if os(macOS)
/// An opt-in, fresh local office owned exclusively by this test. The helper is
/// the actual Agency binary. No pairing, hosted provider, or user data is used.
@Test @MainActor func appleFoundationCompletesAnOfficeAssignment() async throws {
    guard let helper = ProcessInfo.processInfo.environment["AGENCY_VERIFY_APPLE_OFFICE"] else { return }
    try #require(AppleModelBridge.Availability.current == .ready)
    try await withTestOffice(helper) { studio,api,_ in
        let bridge = AppleModelBridge()
        let registration = try await bridge.start(context:AppleModelBridge.contextSize)
        defer { bridge.stop() }
        try await api.registerAppleModel(registration)
        await studio.refresh(force:true)
        let current = try #require(studio.state.profile("apple"))
        #expect(current.local && current.ready && current.baseURL.isEmpty)
        #expect(studio.state.defaultModel == "apple")
        let inventory: SetupScan = try await api.fetch("setup/scan")
        #expect(inventory.choices(onDevice:true).contains(where:{ $0.provider.id == "apple" && $0.model.id == "apple-foundation" }))
        let flow = OfficeSetup(studio:studio)
        defer {
            flow.finish()
            let key = flow.preferences.key.replacingOccurrences(of:"agency.setup.2.",with:"agency.setup.1.")
            UserDefaults.standard.removeObject(forKey:key + ".officeVoice")
            UserDefaults.standard.removeObject(forKey:key + ".deviceVoice")
        }
        let option = try #require(flow.recommendation)
        #expect(option.id == "apple")
        var selected = ""
        flow.startLocal(option) { selected = $0 }
        for _ in 0..<100 where flow.busy { try await Task.sleep(for:.milliseconds(100)) }
        try #require(selected == "apple")
        #expect(!flow.preferences.usesOffice())
        let speech = try await api.voiceSettings()
        #expect(speech.fast == "apple" && speech.deep.isEmpty)
        let brief = "Write one short friendly invitation to a picnic at the park, in under fifteen words."
        let reply = await studio.submit(.init(action:"run",preset:"director",model:selected,brief:brief))
        let jobID = try #require(reply?.id.nonempty)
        for _ in 0..<360 {
            if let job = studio.state.job(jobID), job.finished || job.status == "waiting" { break }
            try await Task.sleep(for:.milliseconds(250))
            await studio.refresh(force:true)
        }
        let job = try #require(studio.state.job(jobID))
        print("Local Director assignment status \(job.status), model \(job.model), artifacts \(job.artifacts.count), tokens \(job.spent)")
        try #require(job.status == "done" && job.model == "apple" && !job.result.trimmed.isEmpty)
        print("Sample assignment output: \(job.result.prefix(240))")
        #expect(job.result.localizedStandardContains("picnic") && job.result.localizedStandardContains("park"))
        #expect(job.result.split(whereSeparator:\.isWhitespace).count < 15)
        #expect(!job.result.localizedStandardContains("evidence") && !job.result.localizedStandardContains("delegate"))
        let proof = studio.state.events(in:jobID).first { $0.kind == "artifact" && $0.model == "apple" }
        #expect(proof != nil && (proof?.cost ?? 0) == 0)
        #expect((proof?.tokens ?? 0) > 0)
        if ProcessInfo.processInfo.environment["AGENCY_VERIFY_CONTINUITY"] == "1" {
            let allowed = try await api.canContinue(job)
            try #require(allowed)
            var followUp = WakeSchedule.continuing(job,in:studio.state)
            followUp.brief = "Write a thank-you to guests after the park picnic. Begin your message with the words Thank you."
            followUp.name = "Picnic follow-up"
            try #require(followUp.trigger == "manual" && followUp.matchesOriginal(in:studio.state))
            let save = try #require(followUp.saveAction(approved:false))
            let created = await studio.submit(save)
            let saved = try #require(studio.state.schedules.first(where:{ $0.id == created?.id }))
            try #require(saved.sourceJob == job.id && saved.sourceVersion == job.revision)
            try #require(saved.room == job.room && saved.model == job.model && saved.budget == job.budget)
            let wake = await studio.submit(.init(action:"wake",id:saved.id))
            let nextID = try #require(wake?.id.nonempty)
            for _ in 0..<360 {
                if studio.state.job(nextID)?.finished == true { break }
                try await Task.sleep(for:.milliseconds(250))
                await studio.refresh(force:true)
            }
            let next = try #require(studio.state.job(nextID))
            #expect(next.status == "done" && !next.result.trimmed.isEmpty)
            #expect(next.source == "schedule/" + saved.id)
            #expect(next.preset == job.preset && next.room == job.room && next.model == job.model)
            #expect(Set(job.artifacts.map(\.id)).isSubset(of:Set(next.artifacts.map(\.id))))
            #expect(studio.state.events(in:nextID).contains(where:{ $0.kind == "checkpoint" }))
            #expect(next.result != job.result)
            #expect(next.result.localizedStandardContains("thank"))
            print("Manual continuation \(next.status), original files \(job.artifacts.count), total files \(next.artifacts.count), reply: \(next.result.prefix(200))")
        }
        try await api.registerAppleModel(nil)
        await studio.refresh(force:true)
        #expect(studio.state.profile("apple")?.ready == false)
        #expect(studio.state.defaultModel != "apple")
        let snapshot = try JSONEncoder().encode(studio.state)
        #expect(!snapshot.contains(Data(registration.key.utf8)))
    }
}

@MainActor func withTestOffice(_ helper: String,
                               verify: @MainActor (Studio,StudioAPI,URL) async throws -> Void) async throws {
    let manager = FileManager.default
    let home = testStorageRoot.appendingPathComponent("apple-check-" + UUID().uuidString,isDirectory:true)
    try manager.createDirectory(at:home,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    defer { try? manager.removeItem(at:home) }

    let host = Process(), output = Pipe(), owner = Pipe()
    host.executableURL = URL(fileURLWithPath:helper)
    host.currentDirectoryURL = home
    host.arguments = ["studio","serve","--listen","127.0.0.1:0","--home",home.path]
    host.environment = [
        "HOME":home.path,"TMPDIR":home.path,"PATH":"/usr/bin:/bin","AGENCY_STUDIO_HOME":home.path,
        "AGENCY_STUDIO_LIFETIME":"parent-pipe","GOMAXPROCS":"1","GOMEMLIMIT":"256MiB","GOTELEMETRY":"off"
    ]
    host.standardInput = owner
    host.standardOutput = output
    host.standardError = FileHandle.nullDevice
    try host.run()
    defer {
        try? owner.fileHandleForWriting.close()
        if host.isRunning { host.terminate() }
        host.waitUntilExit()
    }
    let banner = String(decoding:output.fileHandleForReading.availableData,as:UTF8.self)
    let endpoint = try #require(banner.split(separator:"\n").map(String.init).first(where:{ $0.hasPrefix("http://127.0.0.1:") }))
    let token = try String(contentsOf:home.appendingPathComponent("owner.token"),encoding:.utf8)
    let identity = try OfficeIdentity(endpoint,token:token)
    let studio = Studio()
    await studio.connect(identity,remember:false)
    defer { studio.disconnect() }
    try #require(studio.owner && studio.online && studio.state.localOnly)
    // A loopback address alone must not trigger implicit registration.
    try #require(!studio.usingNativeOffice)
    let api = try #require(studio.api)
    try await verify(studio,api,home)

}
#endif
