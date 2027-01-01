import Foundation
import SwiftUI
import Testing
@testable import Agency

@Test func originsAndSecrets() throws {
    for bad in ["file:///Users/me", "http://my-office.local", "https://token:pass@test", "https://example.test/a",
                "https://example.test?auth=example", "https://host.test#fragment", "http://example.com:0"] {
        #expect(throws: StudioError.self) { try OfficeIdentity(bad, token:"unit") }
    }
    #expect(throws:StudioError.self) { try OfficeIdentity("http://localhost:7463",token:"a\r\nforged") }
    #expect(throws:StudioError.self) { try OfficeIdentity("http://localhost:7463",token:"t",pin:"abcd") }
    let id = try OfficeIdentity("https://office.test:7463",token:"private",pin:Array(repeating:"DE",count:32).joined(separator:":"))
    #expect(id.fingerprint == String(repeating:"de",count:32))
    let client = StudioAPI(id)
    let request = try client.request("voice/voices",query:[.init(name:"q",value:"search & more")])
    #expect(request.url?.host == "office.test")
    #expect(request.url?.path == "/api/voice/voices")
    #expect(request.url?.absoluteString.contains("private") == false)
    #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer private")
    #expect(throws:StudioError.self) { try client.request("../secrets") }
}

@Test func rawIPCIsNotBase64() throws {
    let line = try IPCMessage.line(.handshake,payload:IPCHandshake(orgId:"office",clientType:"desktop"))
    let value = try #require(JSONSerialization.jsonObject(with:line) as? [String:Any])
    #expect(line.last == 10)
    #expect((value["payload"] as? [String:String])?["orgId"] == "office")
    let input = Data(#"{"type":"broadcast","payload":{"actorId":"maker.builder","message":"Ready","createdAt":1234}}"#.utf8)
    let content = try JSONDecoder().decode(IPCPayload<IPCBroadcastPayload>.self,from:input)
    #expect(content.payload.actorId == "maker.builder")
}

@Test func nullSlices() throws {
    let data = Data(#"{"version":1,"rev":5,"host":"test","localOnly":true,"events":null}"#.utf8)
    let office = try JSONDecoder().decode(OfficeState.self,from:data)
    #expect(office.rev == 5 && office.events.isEmpty && office.profiles.isEmpty)
    let action = OfficeAction(action:"revise",job:"item",brief:"Replace",version:4)
    let raw = try JSONEncoder().encode(action)
    let decoded = try #require(JSONSerialization.jsonObject(with:raw) as? [String:Any])
    #expect(decoded.count == 4)
    #expect(decoded["version"] as? Int == 4)
}

@Test func bindingsAndGaps() throws {
    let a = Agent(id:"a.lead",name:"Lead",role:"A")
    let b = Agent(id:"b.helper",name:"Helper",role:"B")
    let team = Preset(roles:[OfficeRole(id:"a",partners:[a]),OfficeRole(id:"b",partners:[b])],edges:[[1,2]])
    let steps = [
        RunEvent(seq:1,id:"1",at:"2027-01-01T00:00:00Z",actor:"a.lead",target:"b.helper",progress:34),
        RunEvent(seq:2,id:"2",at:"2027-01-01T00:00:00Z",kind:"failed",actor:"b.helper",progress:27),
        RunEvent(seq:3,id:"3",at:"2027-01-01T00:00:04.100Z",actor:"b",target:"a.lead",progress:85)
    ]
    let trace = Trace(team,steps)
    #expect(trace.positions[0] == 0 && trace.positions[2] == 1)
    #expect(trace.positions[1] > 0 && trace.positions[1] < 0.5)
    #expect(trace.event(at:1)?.progress == 27 && trace.event(at:1)?.reversal == true)
    #expect(trace.closest(0.21) == 1)
    #expect(trace.routes(from:team.roles[0]).map(\.id) == ["b"])
    #expect(trace.lanes == [[0,2],[0,1,2]])
    #expect(Trace(team,[]).closest(0.1) == nil)
}

@Test func importingDoesNotTransferGrants() throws {
    let agent = Agent(id:"director.lead",name:"Lead",mission:"Review only",tools:["shell"],model:"personal",
                      voice:"private",memory:"office",prompt:"internal",mcp:["sensitive"],plugins:["bank"],data:["all"])
    let template = Preset(id:"director",roles:[OfficeRole(id:"director",partners:[agent])],adoptedFrom:"private-run")
    let sanitized = try template.asNewTeam()
    let person = try #require(sanitized.people.first)
    #expect(sanitized.id.isEmpty && sanitized.adoptedFrom == nil)
    #expect(person.id != agent.id && person.name == agent.name)
    #expect(person.tools.isEmpty && person.plugins.isEmpty && person.mcp.isEmpty && person.data.isEmpty)
    #expect(person.prompt.isEmpty && person.model.isEmpty && person.voice.isEmpty && person.memory.isEmpty)
}

@Test func liveOfficeWhenRequested() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let url = env["AGENCY_TEST_ORIGIN"],let secret = env["AGENCY_TEST_TOKEN_FILE"] else { return }
    let identity = try OfficeIdentity(url, token:String(contentsOfFile:secret,encoding:.utf8),pin:env["AGENCY_TEST_PIN"] ?? "")
    let api = StudioAPI(identity)
    let first = try await api.state(etag:nil)
    let (state,tag) = try #require(first)
    let user: PairedDevice = try await api.fetch("me")
    #expect(!user.revoked)
    #expect(state.preset("studio")?.roles.count == 10)
    #expect(state.preset("studio")?.people.count == 20)
    #expect(state.preset("studio")?.edges.count == 22)
    #expect(tag != nil)
    let retry = try await api.state(etag:tag)
    #expect(retry == nil || (retry?.0.rev ?? 0) > state.rev)
    let audio = try await api.voiceSettings()
    #expect(audio.providers.contains { $0.id == "elevenlabs" })
    #expect(audio.providers.contains { $0.id == "fish" })
    if let job = state.jobs.first {
        let team: Preset = try await api.fetch("jobs/"+job.id+"/team")
        #expect(team.id == job.preset)
        if let file = job.artifacts.first {
            let bytes = try await api.artifact(file)
            #expect(bytes.count == file.size)
        }
    }
}

@Test @MainActor func studioArtworkLoadsAcrossAppearances() throws {
    for file in ["Coast", "Coast-night", "Coast-portrait", "Coast-portrait-night"] {
        let image = try #require(OfficeArtwork.read(file))
        #expect(min(image.width, image.height) > 750)
        #expect((image.height > image.width) == file.contains("portrait"))
    }
}

@Test func officeLabelsUseParticipantNames() {
    let person = Agent(id: "publisher.verifier", name: "Verifier", role: "Publisher")
    let office = OfficeState(agents: [person])
    let entry = RunEvent(actor: "publisher.verifier", target: "user")
    #expect(office.route(entry) == "Publisher · Verifier → You")
    #expect(office.participant(UUID().uuidString) == "Paired device")
    #expect(entry.actor == "publisher.verifier")
}

@Test func fourOfficeFinishesHaveStablePreferenceKeys() {
    #expect(OfficeFinish.allCases.map(\.rawValue) == ["limestone", "crystal", "sea", "titanium"])
}

@Test func orbitHoldsItsPlaceWhileInactive() {
    var clock = OrbitClock()
    clock.setRunning(true, at: 10)
    clock.setRunning(false, at: 17)
    #expect(clock.elapsed(at: 800) == 7)
    clock.setRunning(true, at: 800)
    #expect(clock.elapsed(at: 806) == 13)
    clock.setRunning(true, at: 811)
    #expect(clock.elapsed(at: 812) == 19)
    #expect(OfficeWindow.allCases.map(\.rawValue) == ["observatory", "coast", "seoul", "anafi", "bernina", "kyoto", "wadi"])
    #expect(OfficeFinish.preference != OfficeWindow.preference)
}

private struct WindowCase: Sendable {
    let width: CGFloat, height: CGFloat
    let compact: Bool
    let text: DynamicTypeSize
    let arrangement: InstrumentLayout.Arrangement

    init(_ width: CGFloat, _ height: CGFloat, _ compact: Bool, _ text: DynamicTypeSize,
         _ arrangement: InstrumentLayout.Arrangement) {
        self.width = width
        self.height = height
        self.compact = compact
        self.text = text
        self.arrangement = arrangement
    }

    var layout: InstrumentLayout {
        InstrumentLayout(size: CGSize(width: width, height: height), compact: compact,
                         largeText: text >= .xxLarge, accessibleText: text.isAccessibilitySize)
    }
}

// Flat measurements exercise the same transitions that occur during folding,
// split-screen resizing, keyboard presentation and accessibility text changes.
private let windowCases: [WindowCase] = [
    .init(320, 568, true, .large, .focused),
    .init(390, 844, true, .large, .focused),
    .init(466, 678, true, .large, .focused),
    .init(466, 678, false, .large, .focused),
    .init(466, 330, true, .large, .focused),
    .init(678, 466, true, .large, .focused),
    .init(626, 890, false, .large, .stacked),
    .init(626, 890, true, .large, .stacked),
    .init(626, 890, true, .accessibility2, .focused),
    .init(744, 510, true, .large, .linked),
    .init(744, 510, false, .large, .linked),
    .init(744, 812, false, .xxxLarge, .stacked),
    .init(890, 626, true, .large, .linked),
    .init(890, 626, false, .large, .linked),
    .init(890, 626, false, .xxxLarge, .linked),
    .init(890, 626, true, .accessibility1, .focused),
    .init(890, 308, false, .large, .linked),
    .init(1024, 768, false, .large, .linked),
    .init(1194, 834, false, .accessibility5, .focused),
    .init(1366, 1024, false, .xxLarge, .linked),
    .init(1880, 1040, false, .large, .linked)
]

@Test(arguments: windowCases)
private func instrumentCapacity(_ sample: WindowCase) {
    let layout = sample.layout
    #expect(layout.arrangement == sample.arrangement)
    #expect(layout.usableWidth + 2 * layout.margin <= sample.width)
    if layout.arrangement == .linked {
        #expect(layout.mapWidth >= 304)
        #expect(layout.usableWidth - layout.mapWidth - layout.gap >= 352)
    } else {
        #expect(layout.mapWidth == layout.usableWidth)
    }
    if sample.text.isAccessibilitySize {
        #expect(InstrumentLayout.stackedOffice(available: sample.width, accessibleText: true))
    }
}

@Test @MainActor func sceneHoldsRunAcrossLayoutTransitions() {
    let office = Desk()
    office.intent = "Keep this text while I compare revisions."
    office.select(job: "first")
    office.selectedTeam = "studio"
    let cursor = office.cursor(for: "first")
    let events = [RunEvent(id: "plan"), RunEvent(id: "review"), RunEvent(id: "done")]
    cursor.scrub(to: 1, in: events, time: 20)
    cursor.roleID = "challenger"
    cursor.graphMode = 1
    cursor.toggle(in: events)
    for sample in windowCases {
        #expect(sample.layout.arrangement == sample.arrangement)
        let restored = office.cursor(for: "first")
        #expect(restored === cursor)
        #expect(restored.eventID == "review")
        #expect(restored.index(in: events) == 1)
        #expect(restored.graphMode == 1)
        #expect(restored.roleID == "challenger")
        #expect(restored.playing)
        #expect(office.currentDestination == .run("first"))
        #expect(office.intent == "Keep this text while I compare revisions.")
        #expect(office.selectedTeam == "studio")
    }
    #expect(cursor.index(in: [RunEvent(id: "earlier")] + events) == 2)
    #expect(office.cursor(for: "second").eventID == nil)
    let otherScene = Desk()
    #expect(otherScene.cursor(for: "first").eventID == nil)
    #expect(otherScene.intent.isEmpty)
    cursor.advance(in: events)
    #expect(cursor.eventID == "done")
    #expect(!cursor.playing)
    #expect(cursor.roleID == "challenger")
}

@Test @MainActor func manualScrubsAloneFireBoundedSelectionFeedback() {
    let cursor = RunCursor()
    let events = [RunEvent(id: "a"), RunEvent(id: "b"), RunEvent(id: "c")]
    cursor.scrub(to: 2, in: events, time: 0)
    #expect(cursor.feedback == 0)
    cursor.scrub(to: 1, in: events, time: 1)
    cursor.scrub(to: 1, in: events, time: 1.25)
    #expect(cursor.feedback == 1)
    cursor.scrub(to: 0, in: events, time: 1.3)
    cursor.scrub(to: 1, in: events, time: 1.31)
    #expect(cursor.feedback == 2)
    cursor.toggle(in: events)
    cursor.advance(in: events)
    cursor.live()
    #expect(cursor.feedback == 2)
    #expect(cursor.eventID == nil)
    #expect(cursor.index(in: events + [RunEvent(id: "new")]) == 3)
}

@Test @MainActor func localAppearanceAndContextualDirector() {
    #expect(StudioAppearance.system.scheme == nil)
    #expect(StudioAppearance.light.scheme == .light)
    #expect(StudioAppearance.dark.scheme == .dark)
    #expect(StudioAppearance.preference != OfficeFinish.preference)
    #expect(StudioAppearance.preference != OfficeWindow.preference)
    let state = OfficeState(rooms: [Room(id: "notes")], jobs: [Job(id: "build", room: "notes")])
    let scene = Desk()
    scene.select(job: "build")
    scene.director(in: state)
    #expect(scene.talk?.room == "notes")
    #expect(scene.talk?.job == "build")
    scene.talk = nil
    scene.select(job: "revoked")
    scene.director(in: state)
    #expect(scene.talk == nil)
    scene.open(room: "notes")
    scene.director(in: state)
    #expect(scene.talk?.room == "notes")
    #expect(scene.talk?.job == nil)
}


@preconcurrency import AVFAudio

@Test func measuredVoiceLevelsRespectNoiseAndHeadroom() {
    #expect(VoiceLevel.normalized(decibels: -80) == 0)
    #expect(VoiceLevel.normalized(decibels: -53) == 0)
    #expect(VoiceLevel.normalized(decibels: -33.5) == 0.5)
    #expect(VoiceLevel.normalized(decibels: -14) == 1)
    #expect(VoiceLevel.normalized(decibels: 0) == 1)
    #expect(VoiceLevel.normalized(rms: 0) == 0)
    #expect(VoiceLevel.normalized(rms: .infinity) == 0)
    #expect(VoiceLevel.normalized(decibels: .nan) == 0)
}

@Test func liveSignalDoesNotRetainAudioAfterBreaks() {
    let meter = VoiceLevel()
    #expect(meter.sample(at: 500) == 0)
    meter.publish(0.66, at: 500)
    #expect(meter.sample(at: 499) == 0)
    #expect(abs(meter.sample(at: 535) - 0.66) < 0.00002)
    #expect(meter.sample(at: 620) < meter.sample(at: 535))
    #expect(meter.sample(at: 680) == 0)
    meter.publish(1.4, at: 800)
    #expect(meter.sample(at: 800) == 1)
    meter.publish(0, at: 801)
    #expect(meter.sample(at: 801) == 0)
    meter.publish(0.8, at: 890)
    meter.clear()
    #expect(meter.sample(at: 891) == 0)
}

@Test func oppositePhaseChannelsStillMeasureEnergy() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16))
    #expect(VoiceLevel.pcm(buffer) == 0)
    buffer.frameLength = 16
    let samples = try #require(buffer.floatChannelData)
    for i in 0..<16 {
        samples[0][i] = 0.1
        samples[1][i] = -0.1
    }
    #expect(abs(VoiceLevel.pcm(buffer) - VoiceLevel.normalized(decibels: -20)) < 0.0001)
    for i in 0..<16 { samples[1][i] = 0 }
    #expect(abs(VoiceLevel.pcm(buffer) - VoiceLevel.normalized(rms: sqrt(0.005))) < 0.0001)
    for i in 0..<16 { samples[0][i] = 0 }
    #expect(VoiceLevel.pcm(buffer) == 0)
}

@Test func speechWordCuesAreSeparateFromVolumeAndIgnoreOldUtterances() {
    let tracker = SpeechCueState()
    let first = NSObject(), next = NSObject()
    let a = ObjectIdentifier(first), b = ObjectIdentifier(next)
    tracker.arm()
    #expect(!tracker.speaking)
    tracker.began(a)
    #expect(tracker.speaking)
    #expect(tracker.cue(at: 500) == 0)
    tracker.word(a, at: 500)
    #expect(tracker.cue(at: 500) == 1)
    #expect(tracker.cue(at: 655) == 0)
    tracker.began(b)
    tracker.word(a, at: 700)
    tracker.finished(a)
    #expect(tracker.speaking && tracker.cue(at: 701) == 0)
    tracker.word(b, at: 708)
    #expect(tracker.cue(at: 721) > 0)
    tracker.clear()
    tracker.word(b, at: 730)
    tracker.began(b)
    #expect(!tracker.speaking)
    #expect(tracker.cue(at: 731) == 0)
    withExtendedLifetime((first, next)) {}
}


@Test func voiceBandHasOneReversedSeamAtEverySignalLevel() {
    for phase in [-2.15, 0, 1.73, 5.8] {
        for energy in [0.0, 0.36, 1.0] {
            for u in [0.0, 0.71, 3.2] {
                for v in [-1.0, -0.63, 0, 0.39, 1] {
                    let a = VoiceBandMesh.edge(u: u, v: v, energy: energy, phase: phase)
                    let b = VoiceBandMesh.edge(u: u + VoiceBandMesh.tau, v: -v, energy: energy, phase: phase)
                    #expect(abs(a.x - b.x) < 1e-8)
                    #expect(abs(a.y - b.y) < 1e-8)
                    #expect(abs(a.z - b.z) < 1e-8)
                }
            }
        }
    }
}

@Test func voiceBandScalesWithAvailableSpace() {
    let normal = VoiceBandMesh.Pitch(width: 545, height: 178)
    let phone = VoiceBandMesh.Pitch(width: 338, height: 130)
    let tile = VoiceBandMesh.Pitch(width: 195, height: 130)
    #expect(normal.segments == phone.segments)
    #expect(tile.segments < normal.segments)
    #expect(abs(normal.scale - 178 * 0.414) < 1e-8)
    #expect(abs(tile.scale - 195 * 0.268) < 1e-8)
}

@Test func directorRibbonMeasuresAttackReleaseAndDirection() {
    var hearing = VoiceBandMotion()
    var responding = VoiceBandMotion()
    hearing.step(input: 1, output: 0, wordCue: 0, seconds: 0.048)
    responding.step(input: 0, output: 1, wordCue: 0, seconds: 0.048)
    #expect(abs(hearing.input - (1 - exp(-1.0))) < 1e-8)
    #expect(abs(hearing.phase - hearing.input * 4.4 * 0.048) < 1e-8)
    #expect(hearing.phase > 0 && responding.phase < 0)
    #expect(abs(hearing.phase + responding.phase) < 1e-8)
    let before = hearing.input
    hearing.step(input: 0, output: 0, wordCue: 0, seconds: 0.155)
    #expect(abs(hearing.input - before * exp(-1.0)) < 1e-8)
    for _ in 0..<75 { hearing.step(input: 0, output: 0, wordCue: 0, seconds: 1.0 / 30) }
    let still = hearing
    hearing.step(input: 0, output: 0, wordCue: 0, seconds: 1.0 / 30)
    #expect(!hearing.hasEnergy && still == hearing)
}

@Test func systemWordsIlluminateOnlyTheRim() {
    var visual = VoiceBandMotion()
    visual.step(input: 0, output: 0, wordCue: 0.85, seconds: 1.0 / 30)
    #expect(visual.phase == 0 && visual.energy == 0)
    #expect(visual.wordCue == 0.85 && visual.wordAngle < 0)
    let angle = visual.wordAngle
    visual.step(input: 0, output: 0, wordCue: 0, seconds: 0.08)
    #expect(visual.wordAngle == angle)
    #expect(!visual.hasEnergy)
    visual.step(input: 0.7, output: 0.7, wordCue: 0, seconds: 0.07)
    #expect(visual.phase == 0)
    #expect(visual.energy <= 1)
    visual.rest()
    #expect(!visual.hasEnergy)
}


@Test func observatoryOnlyUsesTheVisibleRunningJob() {
    let old = Job(status: "running", progress: 99, updated: "2027-01-01T01:12:58Z")
    let latest = Job(status: "running", progress: 50, updated: "2027-01-01T01:12:58.803Z")
    let held = Job(status: "waiting", progress: 100, updated: "2027-01-01T02:00:00Z")
    #expect(abs(OrbitPace.target(online: true, visible: [held, latest, old]) - 1.5125) < 1e-9)
    #expect(OrbitPace.target(online: false, visible: [latest]) == 0.24)
    #expect(OrbitPace.target(online: true, visible: [held]) == 0.24)
    #expect(OrbitPace.target(online: true, visible: [Job(status: "queued")]) == 0.24)
    #expect(OrbitPace.target(online: true, visible: [Job(status: "paused")]) == 0.24)
    #expect(OrbitPace.target(online: true, visible: [Job(status: "done")]) == 0.55)
    #expect(OrbitPace.target(online: true, visible: []) == 0.55)
    #expect(OrbitPace.target(online: true, visible: [Job(status: "running", progress: -4)]) == 0.9)
    #expect(abs(OrbitPace.target(online: true, visible: [Job(status: "running", progress: 250)]) - 3.35) < 1e-9)
}

@Test func orbitEasesVelocityWithoutChangingPhase() {
    var clock = OrbitClock(speed: OrbitPace.idle)
    clock.setRunning(true, at: 100)
    let before = clock.elapsed(at: 115)
    clock.setSpeed(3.35, at: 115)
    #expect(abs(clock.elapsed(at: 115) - before) < 1e-10)
    #expect(abs(clock.speed(at: 115) - OrbitPace.idle) < 1e-10)
    #expect(clock.speed(at: 116) > OrbitPace.idle && clock.speed(at: 116) < 3.35)
    let next = clock.elapsed(at: 118)
    clock.setSpeed(OrbitPace.held, at: 118)
    #expect(abs(clock.elapsed(at: 118) - next) < 1e-10)
    clock.setRunning(false, at: 119)
    let stopped = clock.elapsed(at: 119)
    clock.setSpeed(OrbitPace.idle, at: 250)
    #expect(clock.elapsed(at: 800) == stopped)
    clock.setRunning(true, at: 800)
    #expect(clock.elapsed(at: 800) == stopped)
    #expect(clock.elapsed(at: 801) > stopped)
}

@Test func panoramaWrapAndLensStayInsideTheThreePanels() {
    #expect(abs(OrbitCamera.period - 2.76) < 1e-12)
    #expect(abs(OrbitCamera.wrap(-0.01) - 2.75) < 1e-10)
    #expect(abs(OrbitCamera.wrap(2.76 + 0.163) - 0.163) < 1e-10)
    let radius = OrbitCamera.coverage(at: 1) / 2
    #expect(radius / 3 < OrbitCamera.guardBand)
    #expect(0.524 + 0.057 + 0.011 + radius < 1)
    #expect(0.524 - 0.057 - 0.011 - radius > 0)
    for t in [0.0, 40, 320, 575.4, 614.8, 1800, 10000] {
        let camera = OrbitCamera(time: t)
        #expect(camera.x >= 0 && camera.x < OrbitCamera.period)
        #expect(abs(camera.roll) <= 0.182)
        let next = OrbitCamera(time: t + 0.01)
        #expect(abs(next.travel - camera.travel) < 0.00009)
    }
}

@Test @MainActor func panoramaAssetsPreserveProjectionAspectRatio() throws {
    for name in ["Orbit", "Reach", "Veil"] {
        let source = try #require(OfficeArtwork.read(name))
        #expect(source.width == 3 * source.height)
        #expect(source.height >= 720)
    }
}

@Test func voiceLiftDipsOnceAndReturnsToTheInset() {
    let parked = RibbonSuspension()
    var pose = parked
    pose.step(raised: true, input: 0, output: 0, seconds: 0.365 / 2, reduced: false)
    #expect(pose.offset > parked.offset && pose.pitch > 0)
    #expect(pose.transitioning)
    let a = VoiceBandMesh.edge(u: 1.21, v: 0.68, energy: 0.53, phase: 1.21, pitch: pose.pitch, yaw: pose.yaw)
    let b = VoiceBandMesh.edge(u: 1.21 + VoiceBandMesh.tau, v: -0.68, energy: 0.53, phase: 1.21, pitch: pose.pitch, yaw: pose.yaw)
    #expect(abs(a.x-b.x) < 1e-8 && abs(a.y-b.y) < 1e-8 && abs(a.z-b.z) < 1e-8)
    pose.step(raised: true, input: 0, output: 0, seconds: 0.365 / 2, reduced: false)
    #expect(pose.scale > parked.scale * 1.7)
    #expect(pose.pitch == 0 && pose.roll == 0 && pose.offset < parked.offset)
    let still = pose
    pose.step(raised: true, input: 0, output: 0, seconds: 1.5, reduced: false)
    #expect(pose == still)
    pose.step(raised: false, input: 0, output: 0, seconds: 0.225, reduced: false)
    #expect(pose == parked)
}

@Test func measuredLeanIsBoundedAndRespectsReducedMotion() {
    var hearing = RibbonSuspension()
    var speaking = RibbonSuspension()
    var silent = RibbonSuspension()
    hearing.step(raised: true, input: 1, output: 0, seconds: 5, reduced: false)
    speaking.step(raised: true, input: 0, output: 1, seconds: 5, reduced: false)
    silent.step(raised: true, input: 0, output: 0, seconds: 5, reduced: false)
    #expect(hearing.roll > 0 && hearing.roll <= Double.pi / 45)
    #expect(speaking.roll < 0 && speaking.roll >= -Double.pi / 45)
    #expect(abs(hearing.offset - silent.offset - 0.025) < 1e-8)
    #expect(abs(speaking.offset - silent.offset + 0.015) < 1e-8)
    hearing.step(raised: true, input: 1, output: 0, seconds: 0.01, reduced: true)
    #expect(hearing == RibbonSuspension())
}

@Test func closedSilkProfileTurnsItsThicknessOverAtTheSeam() {
    let radius = VoiceBandMesh.roundover
    #expect(abs(radius - 0.073) < 1e-12)
    for energy in [0.0, 0.4, 1.0] {
        for u in [0.0, 0.5, 2.7, 4.6] {
            let width = VoiceBandMesh.halfWidth(u: u, energy: energy, phase: 1.35)
            for i in 0..<VoiceBandMesh.halfCount {
                let p = VoiceBandMesh.profile(i, width: width)
                let q = VoiceBandMesh.profile(i + VoiceBandMesh.halfCount, width: width)
                #expect(abs(p.x + q.x) + abs(p.y + q.y) < 1e-10)
                #expect(abs(p.z + q.z) + abs(p.w + q.w) < 1e-10)
                #expect(abs(p.x) <= width + 1e-10 && abs(p.y) <= radius + 0.0221)
                let a = VoiceBandMesh.edge(u: u, v: p.x/width, energy: energy, phase: 1.35, zLocal: p.y)
                let b = VoiceBandMesh.edge(u: u + VoiceBandMesh.tau, v: q.x/width, energy: energy, phase: 1.35, zLocal: q.y)
                #expect(abs(a.x-b.x) < 1e-8 && abs(a.y-b.y) < 1e-8 && abs(a.z-b.z) < 1e-8)
            }
        }
    }
}

@Test func goldOnlyRisesOnContemporaneousVoiceEvidence() {
    var frame = VoiceBandMotion()
    let dt = 1.0 / 30
    frame.step(input: 1, output: 0, wordCue: 0, seconds: dt)
    frame.step(input: 0, output: 1, wordCue: 0, seconds: dt)
    #expect(frame.input > 0 && frame.output > 0 && frame.overlap == 0)
    frame.step(input: 0.39, output: 1, wordCue: 0, seconds: dt)
    frame.step(input: 1, output: 0.22, wordCue: 0, seconds: dt)
    frame.step(input: 1, output: 0, wordCue: 1, seconds: dt)
    frame.step(input: 1, output: 0, wordCue: 0.3, seconds: dt, systemSpeaking: true)
    #expect(frame.overlap == 0)
    frame.step(input: 0.8, output: 0.8, wordCue: 0, seconds: dt)
    let warm = frame.overlap
    #expect(abs(warm - (1 - exp(-dt * 1.3 / 0.048))) < 1e-8)
    frame.step(input: 0, output: 0, wordCue: 0, seconds: 0.155 / 1.3)
    #expect(abs(frame.overlap - warm * exp(-1.0)) < 1e-8)
    frame.rest()
    #expect(frame.overlap == 0)
    frame.step(input: 0.71, output: 0, wordCue: 0.98, seconds: dt, systemSpeaking: true)
    #expect(frame.overlap > 0 && frame.output == 0)
}

@Test func automaticVoiceRequiresTwoKnownReadyUnmeteredLocalRoutes() throws {
    var office = OfficeState()
    var fast = ModelProfile()
    fast.id = "fast"
    fast.local = true
    fast.ready = true
    var deep = fast
    deep.id = "deep"
    office.profiles = [fast, deep]
    #expect(VoiceTurn.canAutomate(fast: "fast", deep: "", in: office))
    #expect(VoiceTurn.canAutomate(fast: "fast", deep: "deep", in: office))
    #expect(!VoiceTurn.canAutomate(fast: "unknown", deep: "", in: office))
    office.profiles[1].inputPrice = 0.001
    #expect(!VoiceTurn.canAutomate(fast: "fast", deep: "deep", in: office))
    office.profiles[1].inputPrice = 0
    office.profiles[1].local = false
    #expect(!VoiceTurn.canAutomate(fast: "fast", deep: "deep", in: office))
    office.profiles[0].ready = false
    #expect(!VoiceTurn.canAutomate(fast: "fast", deep: "", in: office))
    let manual = VoiceTurn(room: "office", text: "check", fast: "fast", deep: "")
    var automatic = manual
    automatic.localOnly = true
    let codec = JSONEncoder()
    let a = try #require(JSONSerialization.jsonObject(with: codec.encode(manual)) as? [String: Any])
    let b = try #require(JSONSerialization.jsonObject(with: codec.encode(automatic)) as? [String: Any])
    #expect(a["localOnly"] == nil)
    #expect(b["localOnly"] as? Bool == true)
}

@Test func directorKeepsOneFlightAcrossAutomaticTurnsButWaitsForActualVoice() {
    func raised(_ live: Bool, recording: Bool = false, automatic: Bool = true,
                reopening: Bool = false, answering: Bool = false, playing: Bool = false,
                audible: Bool = false, gap: Double = .infinity) -> Bool {
        DirectorFlight.raised(wasLive: live, recording: recording, automatic: automatic,
                              reopening: reopening, answering: answering, playing: playing,
                              audible: audible, sinceSpeech: gap)
    }
    #expect(!raised(false, reopening: true, answering: true, playing: true))
    #expect(raised(false, recording: true))
    #expect(raised(true, reopening: true))
    #expect(raised(true, answering: true))
    #expect(!raised(true, automatic: false, answering: true))
    #expect(raised(false, automatic: false, audible: true))
    #expect(raised(true, automatic: false, playing: true))
    #expect(raised(true, gap: 0.12))
    #expect(!raised(true, gap: 0.30))
    #expect(!raised(false, gap: 0.01))
}

@Test func directorDockTracksItsSourceAndFitsResizedScenes() {
    for size in [CGSize(width: 320, height: 458), CGSize(width: 466, height: 678),
                 CGSize(width: 890, height: 626), CGSize(width: 1240, height: 800)] {
        let stage = DirectorStage(size: size, accessible: false)
        let home = CGRect(x: size.width - 73, y: 86, width: 51, height: 51)
        #expect(stage.placement(origin: home, lift: 0) == home)
        for lift in [0.1, 0.3, 0.78, 1.0] {
            let frame = stage.placement(origin: home, lift: lift)
            #expect(CGRect(origin: .zero, size: size).contains(frame))
            #expect(frame.width > home.width)
        }
        let live = stage.placement(origin: home, lift: 1)
        #expect(abs(live.midX - size.width * 0.5) < 1e-8)
        #expect(DirectorStage(size: size, accessible: true).compact)
    }
}

@Test func rolledPhoneRimIsAClosedMobiusSection() {
    for i in 0..<VoiceBandMesh.halfCount {
        let p = VoiceBandMesh.profile(i, width: 0.32)
        let q = VoiceBandMesh.profile(i + VoiceBandMesh.halfCount, width: 0.32)
        func point(_ u: Double, _ s: SIMD4<Double>) -> SIMD3<Double> {
            let twist = u * 0.5 - 0.48
            return VoiceBandMesh.rolled(span: s.x, thickness: s.y, cosTwist: cos(twist),
                                        sinTwist: sin(twist), cosU: cos(u), sinU: sin(u))
        }
        let a = point(0, p)
        let b = point(2 * .pi, q)
        #expect(abs(a.x-b.x) + abs(a.y-b.y) + abs(a.z-b.z) < 1e-8)
        #expect(abs(a.x - 1) < 0.10 && abs(a.z) < 0.10)
    }
}

@Test func feedbackUsesOnlyNewConfirmedReceipts() {
    var office = OfficeState()
    office.rev = 10
    office.rooms = [Room(id: "desk")]
    office.jobs = [Job(id: "working", status: "running"), Job(id: "alreadyDone", status: "done")]
    office.decisions = [Decision(id: "existing", room: "desk", status: "pending")]
    var seen = FeedbackReceipts()
    let initial = seen.accept(office, continuous: true)
    #expect(initial == nil)
    office.rev += 1
    office.decisions.append(Decision(id: "new", room: "desk", status: "pending"))
    let review = seen.accept(office, continuous: true)
    let otherWindow = seen.accept(office, continuous: true)
    #expect(review == .review && otherWindow == nil)
    let stale = office
    office.rev += 1
    office.jobs[0].status = "done"
    let complete = seen.accept(office, continuous: true)
    let latePoll = seen.accept(stale, continuous: true)
    #expect(complete == .complete && latePoll == nil)
    office.rev += 1
    office.jobs[0].status = "running"
    office.jobs[0].revision += 1
    let retry = seen.accept(office, continuous: true)
    #expect(retry == nil)
    office.rev += 1
    office.jobs[0].status = "failed"
    office.decisions.append(Decision(id: "second", room: "desk", status: "pending"))
    let failure = seen.accept(office, continuous: true)
    #expect(failure == .attention)
    office.rev += 1
    let noQueue = seen.accept(office, continuous: true)
    #expect(noQueue == nil)
}

@Test func feedbackReconnectAndNewRoomContentsAreSilent() {
    var office = OfficeState()
    var seen = FeedbackReceipts()
    office.rev = 1
    office.jobs = [Job(id: "one", status: "queued"), Job(id: "two", status: "running")]
    _ = seen.accept(office, continuous: false)
    office.rev += 1
    office.jobs[0].status = "done"
    office.decisions.append(Decision(id: "on-break", job: "two", status: "pending"))
    let resume = seen.accept(office, continuous: false)
    #expect(resume == nil)
    office.rev += 1
    office.jobs[1].status = "cancelled"
    office.rooms = [Room(id: "new-access")]
    office.decisions.append(Decision(id: "old", room: "new-access", status: "pending"))
    office.jobs.append(Job(id: "history", status: "failed"))
    let silent = seen.accept(office, continuous: true)
    #expect(silent == nil)
    office.rev += 1
    office.decisions.append(Decision(id: "live", room: "new-access", status: "pending"))
    let live = seen.accept(office, continuous: true)
    #expect(live == .review)
}

@Test func feedbackQuietPathsDoNotConsumeAnAudibleDetent() {
    var gate = FeedbackGate()
    func take(_ time: Double, active: Bool = true, voice: Bool = false,
              sounds: Bool = true, haptics: Bool = true, allowed: Bool = true) -> FeedbackDelivery {
        gate.take(.step, at: time, active: active, voice: voice,
                  sounds: sounds, haptics: haptics, audioAllowed: allowed)
    }
    #expect(take(1.00, active: false) == .quiet)
    #expect(take(1.01, voice: true) == .quiet)
    #expect(take(1.02, sounds: false, haptics: false) == .quiet)
    #expect(take(1.03) == FeedbackDelivery(sound: true, haptic: true))
    #expect(take(1.04) == .quiet)
    #expect(take(1.13, allowed: false) == FeedbackDelivery(sound: false, haptic: true))
    #expect(take(1.23, haptics: false) == FeedbackDelivery(sound: true, haptic: false))
    #expect(take(1.33, sounds: false) == FeedbackDelivery(sound: false, haptic: true))
    #expect(StudioCue.accepted("run") == .send && StudioCue.accepted("switch") == .mode)
    #expect(StudioCue.accepted("test") == nil && StudioCue.accepted("pair") == nil)
}

@Test func feedbackHandsetLeavesTheMicClear() {
    var gate = FeedbackGate()
    let pickup = gate.take(.lift, at: 1, active: true, voice: false, sounds: true,
                           haptics: true, audioAllowed: true)
    let active = gate.take(.dock, at: 2, active: true, voice: true, sounds: true,
                           haptics: true, audioAllowed: true)
    let returned = gate.take(.dock, at: 2.01, active: true, voice: false, sounds: true,
                             haptics: true, audioAllowed: true)
    let preview = gate.take(.lift, at: 3, active: true, voice: false, sounds: true,
                            haptics: true, audioAllowed: true, preview: true)
    #expect(pickup.haptic && !pickup.sound)
    #expect(active == .quiet && returned.sound && returned.haptic)
    #expect(preview.sound && preview.haptic)
}

#if os(macOS)
@Test @MainActor func privateMacHomeSelection() throws {
    let user = URL(fileURLWithPath:"/user",isDirectory:true)
    let work = URL(fileURLWithPath:"/outside",isDirectory:true)
    #expect(PackagedOffice.home(workspace:work,environment:[:],user:user).path == "/outside/private/my-office")
    #expect(PackagedOffice.home(workspace:nil,environment:[:],user:user).path == "/user/.agency/studio")
    #expect(PackagedOffice.home(workspace:work,environment:["AGENCY_STUDIO_HOME":"relative"],user:user).path == "/outside/private/my-office")
    #expect(PackagedOffice.home(workspace:nil,environment:["AGENCY_STUDIO_HOME":"/chosen folder"],user:user).path == "/chosen folder")
}

@Test @MainActor func privateMacWorkspaceDetection() throws {
    let f = FileManager.default
    let base = f.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
    defer { try? f.removeItem(at:base) }
    try f.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    let app = base.appendingPathComponent("artifacts/apple/mac/Agency.app")
    try f.createDirectory(at:app,withIntermediateDirectories:true)
    #expect(PackagedOffice.workspace(near:app) == nil)
    try f.createDirectory(at:base.appendingPathComponent("review/site"),withIntermediateDirectories:true)
    try Data().write(to:base.appendingPathComponent("review/site/index.html"))
    #expect(PackagedOffice.workspace(near:app)?.path == base.resolvingSymlinksInPath().path)
    #expect(PackagedOffice.workspace(near:base.appendingPathComponent("unpacked/Agency.app")) == nil)
    try f.setAttributes([.posixPermissions:0o755],ofItemAtPath:base.path)
    #expect(PackagedOffice.workspace(near:app) == nil)
}
#endif

@preconcurrency import Speech
@Test @MainActor func speechDecisionMayArriveOffMain() async {
    for choice in [SFSpeechRecognizerAuthorizationStatus.authorized, .denied, .restricted, .notDetermined] {
        let allowed = await LocalMicrophone.awaitSpeechDecision { complete in
            DispatchQueue.global(qos: .default).async {
                dispatchPrecondition(condition: .notOnQueue(.main))
                complete(choice)
            }
        }
        MainActor.assertIsolated()
        #expect(allowed == (choice == .authorized))
    }
}
@Test @MainActor func speechDecisionMayBeSynchronous() async {
    let allowed = await LocalMicrophone.awaitSpeechDecision { complete in complete(.authorized) }
    MainActor.assertIsolated()
    #expect(allowed)
}
