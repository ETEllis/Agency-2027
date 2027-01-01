import Testing
@testable import Agency

@Test func directorUsesTheOfficeChoiceOnlyWhenPermittedAndReady() {
    var state = OfficeState()
    state.profiles = [
        ModelProfile(id: "local", local: true, ready: true),
        ModelProfile(id: "picked", local: true, ready: true),
        ModelProfile(id: "offline", local: true, ready: false),
        ModelProfile(id: "hosted", local: false, ready: true)
    ]
    state.defaultModel = "hosted"
    #expect(VoiceTurn.fallbackModel(homeSelection: "picked", owner: true, in: state) == "picked")
    #expect(VoiceTurn.fallbackModel(homeSelection: "picked", owner: false, in: state) == "picked")
    #expect(VoiceTurn.fallbackModel(homeSelection: nil, owner: true, in: state) == "hosted")
    #expect(VoiceTurn.fallbackModel(homeSelection: "offline", owner: true, in: state) == "hosted")
    #expect(VoiceTurn.fallbackModel(homeSelection: "missing", owner: true, in: state) == "hosted")
    #expect(VoiceTurn.fallbackModel(homeSelection: "hosted", owner: false, in: state) == "local")
    state.defaultModel = "local"
    #expect(VoiceTurn.fallbackModel(homeSelection: "hosted", owner: true, in: state) == "hosted")
    state.localOnly = true
    #expect(VoiceTurn.fallbackModel(homeSelection: "hosted", owner: true, in: state) == "local")
}

@Test func suggestedCallModelMustBeReadyLocalAndFree() {
    var state = OfficeState()
    state.profiles = [
        ModelProfile(id: "hosted", local: false, ready: true),
        ModelProfile(id: "offline", local: true, ready: false),
        ModelProfile(id: "input", local: true, ready: true, inputPrice: 1),
        ModelProfile(id: "output", local: true, ready: true, outputPrice: 1)
    ]
    #expect(VoiceTurn.localOption(preferring: "hosted", in: state) == nil)
    state.profiles.append(ModelProfile(id: "first", local: true, ready: true))
    state.profiles.append(ModelProfile(id: "picked", local: true, ready: true))
    #expect(VoiceTurn.localOption(preferring: "picked", in: state)?.id == "picked")
    #expect(VoiceTurn.localOption(preferring: "input", in: state)?.id == "first")
}

@Test @MainActor func localCallIsTemporaryAndKeepsDraftsAndAccessChecks() {
    var state = OfficeState()
    state.profiles = [
        ModelProfile(id: "hosted", local: false, ready: true),
        ModelProfile(id: "nearby", local: true, ready: true)
    ]
    let call = DirectorCall()
    call.settings = SpeechSettings(localOnly: false, providers: [], favorites: [], assignments: [:],
                                   fast: "hosted", deep: "hosted", stt: "local", voice: "elevenlabs:test", options: [:])
    call.fast = "hosted"
    call.deep = "hosted"
    call.output = .office
    call.words = "A private draft"
    call.heldDraft = "Another draft"
    call.automaticRoute = { _ in false }
    #expect(!call.useLocalForCall("nearby", in: state))
    #expect(call.fast == "hosted" && call.deep == "hosted" && call.output == .office)
    #expect(!call.handsFree && call.hosted(in: state))
    call.automaticRoute = { [state] candidate in candidate.localRoute(in: state) }
    #expect(!call.useLocalForCall("hosted", in: state))
    #expect(call.useLocalForCall("nearby", in: state))
    #expect(call.fast == "nearby" && call.deep.isEmpty && call.output == .device)
    #expect(call.handsFree && call.localRoute(in: state))
    #expect(!call.active && !call.mic.recording && !call.mic.preparing)
    #expect(call.words == "A private draft" && call.heldDraft == "Another draft")
    #expect(call.settings?.fast == "hosted" && call.settings?.deep == "hosted")
    #expect(call.settings?.voice == "elevenlabs:test")
}
