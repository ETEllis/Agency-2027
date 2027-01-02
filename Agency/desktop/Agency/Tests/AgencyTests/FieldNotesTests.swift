import Foundation
import Testing
@testable import Agency

@Test func fieldNotesStayWithinTheirOfficeAndRoom() {
    let first = FieldNotesDraft.Scope(zone: UUID(), room: "editing")
    var draft = FieldNotesDraft()
    draft.open(in: first)
    draft.text = "Unsent"
    draft.format = .shots
    draft.open(in: first)
    #expect(draft.text == "Unsent")
    #expect(draft.format == .shots)
    draft.open(in: .init(zone: first.zone, room: "review"))
    #expect(draft.text.isEmpty)
    #expect(draft.format == .episode)
    draft.text = "Private"
    draft.open(in: .init(zone: UUID(), room: "review"))
    #expect(draft.text.isEmpty)
}

@Test func fieldNotesKeepDraftAndFlagOpenQuestions() throws {
    var draft = FieldNotesDraft()
    draft.text = "  \n"
    #expect(draft.brief(keeping: "Existing work") == nil)
    draft.text = "Fog over the ferry\nInterview awaiting permission."
    for format in FieldNotesDraft.Format.allCases {
        draft.format = format
        let result = try #require(draft.brief(keeping: "Existing work"))
        #expect(result.hasPrefix("Existing work\n\n"))
        #expect(result.contains(draft.text))
        #expect(result.contains(format.direction))
        #expect(result.contains("missing facts"))
        #expect(result.contains("rights or consent"))
        #expect(result.contains("Do not send or publish"))
    }
    let copied = try #require(draft.brief(keeping: draft.text))
    #expect(copied.components(separatedBy: draft.text).count == 2)
}

@Test func fieldNotesCheckUTF8SizeAfterCombining() {
    var draft = FieldNotesDraft()
    draft.text = String(repeating: "海", count: 20_000)
    #expect(draft.brief() != nil)
    #expect(draft.brief(keeping: String(repeating: "a", count: 4_000)) == nil)
    draft.text = String(repeating: "海", count: 22_000)
    #expect(draft.brief() == nil)
}

@Test @MainActor func openingTheNotebookPreservesUnsentWork() {
    let desk = Desk()
    let zone = UUID()
    desk.selectedTeam = "research"
    desk.intent = "An unfinished guide"
    desk.openNotes(in: zone)
    desk.fieldNotes.text = "Get permission for interview audio"
    desk.showingNotes = false
    desk.openNotes(in: zone)
    #expect(desk.showingNotes)
    #expect(desk.intent == "An unfinished guide")
    #expect(desk.selectedTeam == "research")
    #expect(desk.fieldNotes.text == "Get permission for interview audio")
    desk.openNotes(in: UUID())
    #expect(desk.fieldNotes.text.isEmpty)
}

import ImageIO
import UniformTypeIdentifiers

private func samplePhoto() throws -> FieldMedia {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let canvas = try #require(CGContext(data:nil,width:2400,height:1200,bitsPerComponent:8,bytesPerRow:0,
        space:colorSpace,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
    canvas.setFillColor(red:1,green:0,blue:0,alpha:1)
    canvas.fill(CGRect(x:0,y:0,width:2400,height:1200))
    let image = try #require(canvas.makeImage())
    let data = NSMutableData()
    let encoder = try #require(CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil))
    CGImageDestinationAddImage(encoder,image,nil)
    try #require(CGImageDestinationFinalize(encoder))
    let source = try #require(CGImageSourceCreateWithData(data as CFData,nil))
    return try FieldMedia.photo(source)
}

@Test func mediaIsBoundToAnOwnedLocalCapableDefault() {
    let apple = ModelProfile(id:"apple",name:"Apple Intelligence",provider:"apple",model:"apple-foundation",local:true,ready:true)
    var active = ModelProfile(id:"starter",name:"Small",provider:"starter",model:"qwen-light",local:true,ready:true)
    var state = OfficeState(defaultModel:"starter",profiles:[apple,active])
    func media(_ native: Bool = true,_ owner: Bool = true,_ vision: Bool = true) -> FieldMedia.Route? {
        FieldMedia.Route.active(in:state,owner:owner,native:native,vision:vision)
    }
    #expect(media() == .photo)
    #expect(media(false) == nil)
    #expect(media(true,false) == nil)
    active.model = "lfm-omni"
    state.profiles = [apple,active]
    #expect(media()?.allowsAudio == true)
    active.ready = false
    state.profiles = [apple,active]
    #expect(media() == nil)
    state.defaultModel = "apple"
    #expect(media() == .apple)
    #expect(media(true,true,false) == nil)
    #expect(media()?.allowsAudio == false)
}

@Test func photosAreScaledAndEncodedWithoutMetadataOrDataURLPrefix() throws {
    let photo = try samplePhoto()
    #expect(photo.data.count < FieldMedia.maxBytes)
    let decoded = try #require(CGImageSourceCreateWithData(photo.data as CFData,nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(decoded,0,nil))
    #expect(image.width == 1280 && image.height == 640)
    let tags = try #require(CGImageSourceCopyPropertiesAtIndex(decoded,0,nil) as? [String:Any])
    #expect(tags[kCGImagePropertyGPSDictionary as String] == nil)
    let encoded = try photo.request("Describe this.",route:.photo)
    let payload = try JSONDecoder().decode([String:String].self,from:encoded)
    #expect(payload["kind"] == "image")
    #expect(payload["data"] == photo.data.base64EncodedString())
    #expect(payload["prompt"] == "Describe this.")
    #expect(throws:FieldMedia.Problem.self) { try photo.request("Describe",route:.apple) }
}

@Test func recordingsAreBoundedMonoPCMAndOnlySentToAnAudioModel() throws {
    let audio = try FieldMedia.wav(Data(repeating:0,count:32_000))
    #expect(audio.data.count == 32_044)
    #expect(audio.data.prefix(4) == Data("RIFF".utf8))
    #expect(audio.data[8..<12] == Data("WAVE".utf8))
    #expect(audio.data[20..<28] == Data([1,0,1,0,128,62,0,0]))
    #expect(audio.data[34..<36] == Data([16,0]))
    let file = testStorageRoot.appendingPathComponent(UUID().uuidString + ".wav")
    try audio.data.write(to:file)
    defer { try? FileManager.default.removeItem(at:file) }
    let reopened = try FieldMedia.recording(at:file)
    #expect(reopened.data == audio.data)
    #expect(throws:FieldMedia.Problem.self) { try audio.request("What is being said?",route:.photo) }
    #expect(throws:FieldMedia.Problem.self) { try FieldMedia.wav(Data(count:960_002)) }
    let payload = try JSONDecoder().decode([String:String].self,from:audio.request("Listen",route:.omni))
    #expect(payload["kind"] == "audio")
    #expect(payload["data"] == audio.data.base64EncodedString())
}

@Test func systemModelVisionWhenRequested() async throws {
    guard ProcessInfo.processInfo.environment["AGENCY_VERIFY_VISION"] == "1" else { return }
    print("On-device Apple image input supported \(FieldMedia.appleVision)")
    if FieldMedia.appleVision {
        let photo = try samplePhoto()
        let result = try await photo.describeOnDevice("What color fills this image? Reply with the color only.")
        print("Local image response: \(result.prefix(48))")
        #expect(result.localizedStandardContains("red"))
    }
}

#if os(macOS)
@Test @MainActor func localOmniOfficeReadsAPhotoAndItsOwnSpeechWhenRequested() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let helper = env["AGENCY_VERIFY_OMNI_OFFICE"], let directory = env["AGENCY_VERIFY_PACK_DIRECTORY"],
          let manifest = env["AGENCY_VERIFY_PACK_MANIFEST"] else { return }
    struct Package: Decodable {
        struct Asset: Decodable { let name: String; let bytes: Int }
        let id, revision: String
        let files: [Asset]
    }
    let packs = try JSONDecoder().decode([Package].self,from:Data(contentsOf:URL(fileURLWithPath:manifest)))
    let pack = try #require(packs.first(where:{ $0.id == "lfm-omni" }))
    try await withTestOffice(helper) { studio,api,home in
        let manager = FileManager.default
        let target = home.appendingPathComponent("models/\(pack.id)/\(pack.revision)")
        try manager.createDirectory(at:target,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        for file in pack.files {
            try #require(!file.name.contains("/") && file.name != "..")
            let original = URL(fileURLWithPath:directory).appendingPathComponent(file.name)
            let destination = target.appendingPathComponent(file.name)
            let before = try manager.attributesOfItem(atPath:original.path)
            try #require((before[.size] as? NSNumber)?.intValue == file.bytes)
            try manager.linkItem(at:original,to:destination)
            let link = try manager.attributesOfItem(atPath:destination.path)
            try #require((before[.systemFileNumber] as? NSNumber) == (link[.systemFileNumber] as? NSNumber))
        }
        let flow = OfficeSetup(studio:studio)
        defer {
            flow.finish()
            let key = flow.preferences.key.replacingOccurrences(of:"agency.setup.2.",with:"agency.setup.1.")
            UserDefaults.standard.removeObject(forKey:key + ".officeVoice")
            UserDefaults.standard.removeObject(forKey:key + ".deviceVoice")
        }
        flow.checkStarter()
        for _ in 0..<100 where flow.starter == nil { try await Task.sleep(for:.milliseconds(100)) }
        try #require(flow.starter?.choices?.first(where:{ $0.id == pack.id })?.state == "installed")
        var selected = ""
        flow.downloadStarter(id:pack.id) { selected = $0 }
        for _ in 0..<720 where flow.busy { try await Task.sleep(for:.milliseconds(250)) }
        print("Pack activation \(flow.starter?.state ?? "unknown") · \(flow.starter?.detail ?? "unknown")")
        try #require(selected == "starter" && studio.state.defaultModel == "starter")
        try #require(studio.state.profile("starter")?.model == pack.id && studio.state.localOnly)
        flow.selectVoice("local")
        for _ in 0..<120 where flow.busy || flow.voiceLookup.loading { try await Task.sleep(for:.milliseconds(100)) }
        let builtIn = flow.choices.filter { $0.id.hasPrefix("local:agency-") }
        print("Local voice catalog \(builtIn.map(\.name))")
        try #require(Set(builtIn.map(\.id)) == ["local:agency-female","local:agency-male"])
        flow.chooseVoice("local",id:"local:agency-female")
        try #require(!flow.needsPolicy && flow.canApplyVoice && flow.localHandsFree && flow.hasPreview)
        var connected = false
        flow.saveVoice { connected = true }
        for _ in 0..<100 where flow.busy { try await Task.sleep(for:.milliseconds(100)) }
        try #require(connected && flow.preferences.usesOffice())
        let settings = try await api.voiceSettings()
        try #require(settings.assignments["director.lead"] == "local:agency-female")
        let sample = try await api.spoken(.init(voice:flow.voiceID,text:"The blue boat is on the lake."))
        try #require(sample.count > 1000 && sample.prefix(4) == Data("RIFF".utf8))
        let file = home.appendingPathComponent("generated-test.wav")
        try sample.write(to:file)
        let voice = try FieldMedia.recording(at:file)
        let words = try await voice.understand(FieldMedia.Kind.audio.prompt,route:.omni,api:api)
        print("Local voice \(sample.count) WAV bytes, local transcript: \(words.prefix(100))")
        #expect(words.localizedStandardContains("boat") && words.localizedStandardContains("lake"))
        let image = try samplePhoto()
        let name = try await image.understand("Name the color filling the photo. One word.",route:.omni,api:api)
        print("Local image response via starter: \(name.prefix(80))")
        #expect(name.localizedStandardContains("red"))
        #expect(studio.state.jobs.isEmpty)
    }
}
#endif
