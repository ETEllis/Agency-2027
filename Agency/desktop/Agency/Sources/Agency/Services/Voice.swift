import Foundation
import Observation
import Synchronization
import Accelerate
@preconcurrency import AVFoundation
@preconcurrency import Speech

struct SpeechSettings: Decodable, Sendable {
    var localOnly: Bool
    var providers: [SpeechProvider]
    var favorites: [String]
    var assignments: [String:String]
    var fast, deep, stt, voice: String
    var options: [String:SpeechOptions]
}

struct SpeechProvider: Decodable, Sendable, Identifiable {
    let id, name: String
    let ready, configured, stt, tts, design, streaming: Bool
    let models: [String]
    let detail: String
}

struct SpeechOptions: Codable, Sendable {
    var model: String?
    var speed, stability, similarity, temperature, topP: Double?
}

struct SpeechUpdate: Encodable, Sendable {
    var favorite, agent, assigned, fast, deep, stt, voice: String?
    var options: [String:SpeechOptions]?
}

struct SpeakerChoice: Decodable, Sendable, Identifiable {
    let id, name, provider, language, description: String
    let preview: Bool
}

struct SpeakerPage: Decodable, Sendable {
    let voices: [SpeakerChoice]
    let next: String
}

struct SpeechRequest: Encodable, Sendable {
    let voice, text: String
    var preview = false
    var options: SpeechOptions? = nil
    var room: String?
    var session: String?
    var revision: Int?
}

struct VoiceTurn: Encodable, Sendable {
    let room, text, fast, deep: String
    var job: String?
    var session = "director"
    var revision: Int?
    var localOnly: Bool? = nil

    // The office picker is a fallback. A saved Director model takes priority in prepare().
    static func fallbackModel(homeSelection: String?, owner: Bool, in state: OfficeState) -> String {
        if let id = homeSelection?.nonempty, let profile = state.profile(id),
           profile.ready, profile.local || (owner && !state.localOnly) {
            return id
        }
        return state.preferredProfile(owner: owner)?.id ?? ""
    }

    static func localOption(preferring model: String, in state: OfficeState) -> ModelProfile? {
        if let current = state.profile(model), eligible(current) { return current }
        return state.profiles.first(where: eligible)
    }

    private static func eligible(_ profile: ModelProfile) -> Bool {
        !profile.id.isEmpty && profile.local && profile.ready && profile.inputPrice == 0 && profile.outputPrice == 0
    }

    static func canAutomate(fast: String, deep: String, in state: OfficeState) -> Bool {
        guard !fast.isEmpty else { return false }
        let profiles = [fast] + (deep.isEmpty ? [] : [deep])
        return profiles.allSatisfy {
            guard let profile = state.profile($0) else { return false }
            return eligible(profile)
        }
    }
}

struct VoiceEvent: Decodable, Sendable, Identifiable {
    let at, session, room, job: String
    let revision: Int
    let kind, lane, profile, text: String
    let latencyMs: Int
    var id: String { "\(revision)-\(kind)-\(lane)-\(at)" }
}

struct Transcript: Decodable, Sendable {
    let room, session: String
    let revision: Int
    let events: [VoiceEvent]
}

extension StudioAPI {
    func voiceSettings(_ update: SpeechUpdate? = nil) async throws -> SpeechSettings {
        try await fetch("voice/settings",body:update.map { try JSONEncoder().encode($0) })
    }
    func spoken(_ value: SpeechRequest) async throws -> Data {
        var req = try request("voice/speak",body:JSONEncoder().encode(value))
        req.setValue("audio/*",forHTTPHeaderField:"Accept")
        if value.voice.hasPrefix("local:agency-") { req.timeoutInterval = 110 }
        return try await data(req).0
    }

    func streamTurn(_ turn: VoiceTurn, emit: @MainActor @Sendable (VoiceEvent) -> Void) async throws {
        var req = try request("voice/turn",body:JSONEncoder().encode(turn))
        req.timeoutInterval = 185
        req.setValue("text/event-stream",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:req)
        guard let http = response as? HTTPURLResponse else { throw StudioError.issue("The voice connection didn’t open.") }
        guard http.statusCode == 200 else {
            var problem = Data()
            for try await byte in bytes.prefix(4096) { problem.append(byte) }
            let explanation = try? JSONDecoder().decode(ServerProblem.self,from:problem)
            throw StudioError.server(http.statusCode, explanation?.error ?? "Voice is unavailable.")
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let event = try JSONDecoder().decode(VoiceEvent.self,from:Data(line.dropFirst(5).utf8))
            guard event.room == turn.room, event.session == turn.session, event.job == (turn.job ?? "") else {
                throw StudioError.issue("The reply doesn’t match this room and assignment.")
            }
            await emit(event)
            if event.kind == "done" || event.kind == "stale" { return }
        }
        throw StudioError.issue("The voice connection closed early. Refresh the conversation before continuing.")
    }
}

/// One scalar and its monotonic timestamp, owned by a single microphone tap.
/// Publishing is lock-free. The meter retains no samples, text or buffers.
final class VoiceLevel: Sendable {
    private let reading = Atomic<UInt64>(0)

    static var now: UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

    /// Normalize a dBFS measurement. The logarithmic scale expands soft
    /// speech, removes room noise and leaves headroom for louder words.
    static func normalized(decibels: Double) -> Double {
        guard decibels.isFinite else { return 0 }
        return min(1, max(0, (decibels + 53) / 39))
    }

    static func normalized(rms: Double) -> Double {
        guard rms.isFinite && rms > 0 else { return 0 }
        return normalized(decibels: 20 * log10(rms))
    }

    /// Combine channel energies rather than averaging their samples. This
    /// keeps out-of-phase stereo speech from disappearing in the meter.
    static func pcm(_ buffer: AVAudioPCMBuffer) -> Double {
        let n = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let step = Int(buffer.stride)
        guard n > 0, channels > 0, step > 0 else { return 0 }
        var power = 0.0
        if let pointers = buffer.floatChannelData {
            for channel in 0..<channels {
                var level: Float = 0
                vDSP_rmsqv(pointers[channel], vDSP_Stride(step), &level, vDSP_Length(n))
                power += Double(level) * Double(level)
            }
        } else if let pointers = buffer.int16ChannelData {
            for channel in 0..<channels {
                var sum = 0.0
                for index in 0..<n {
                    let value = Double(pointers[channel][index * step]) / 32_768
                    sum += value * value
                }
                power += sum / Double(n)
            }
        } else if let pointers = buffer.int32ChannelData {
            for channel in 0..<channels {
                var sum = 0.0
                for index in 0..<n {
                    let value = Double(pointers[channel][index * step]) / 2_147_483_648
                    sum += value * value
                }
                power += sum / Double(n)
            }
        } else { return 0 }
        return normalized(rms: sqrt(power / Double(channels)))
    }

    func publish(_ value: Double, at stamp: UInt64 = VoiceLevel.now) {
        guard value.isFinite && value > 0 else { clear(); return }
        let fraction = UInt64((min(1, value) * 65_535).rounded())
        reading.store((stamp << 16) | fraction, ordering: .relaxed)
    }

    func clear() { reading.store(0, ordering: .relaxed) }

    func sample(at stamp: UInt64 = VoiceLevel.now) -> Double {
        let sample = reading.load(ordering: .relaxed)
        let time = sample >> 16
        guard sample != 0 && stamp >= time else { return 0 }
        let age = stamp - time
        guard age < 180 else { return 0 }
        let level = Double(sample & 0xFFFF) / 65_535
        return age <= 65 ? level : level * Double(180 - age) / 115
    }
}

/// The system synthesizer owns its audio route. Its real start/finish and
/// range callbacks can drive a distinct indicator, never a volume reading.
final class SpeechCueState: Sendable {
    private struct Snapshot: Sendable {
        var enabled = false
        var utterance: ObjectIdentifier?
        var word: UInt64?
    }
    private let snapshot = Mutex(Snapshot())

    func arm() { snapshot.withLock { $0.enabled = true } }
    func clear() { snapshot.withLock { $0 = Snapshot() } }
    func began(_ id: ObjectIdentifier) {
        snapshot.withLock {
            guard $0.enabled else { return }
            $0.utterance = id
            $0.word = nil
        }
    }
    func word(_ id: ObjectIdentifier, at stamp: UInt64 = VoiceLevel.now) {
        snapshot.withLock { if $0.utterance == id { $0.word = stamp } }
    }
    func finished(_ id: ObjectIdentifier) {
        snapshot.withLock {
            guard $0.utterance == id else { return }
            $0.utterance = nil
            $0.word = nil
        }
    }
    var speaking: Bool { snapshot.withLock { $0.utterance != nil } }
    func cue(at stamp: UInt64 = VoiceLevel.now) -> Double {
        let last = snapshot.withLock { $0.word }
        guard let last, stamp >= last, stamp - last < 155 else { return 0 }
        return 1 - Double(stamp - last) / 155
    }
}

private final class SystemSpeechTiming: NSObject, AVSpeechSynthesizerDelegate {
    let state = SpeechCueState()

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        state.began(ObjectIdentifier(utterance))
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           willSpeakRangeOfSpeechString range: NSRange,
                           utterance: AVSpeechUtterance) {
        guard range.length > 0 else { return }
        state.word(ObjectIdentifier(utterance))
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        state.finished(ObjectIdentifier(utterance))
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        state.finished(ObjectIdentifier(utterance))
    }
}

@MainActor
final class Playback {
    var deviceVoice = ""
    private let voice = AVSpeechSynthesizer()
    private var audio: AVAudioPlayer?
    private var boundary = 0
    private let timing = SystemSpeechTiming()
    private var lastPosition: TimeInterval = -1
    private var lastProgress: UInt64 = 0

    init() { voice.delegate = timing }

    private var systemSpeaking: Bool {
        timing.state.speaking && voice.isSpeaking && !voice.isPaused
    }

    func sampleWordCue() -> Double { systemSpeaking ? timing.state.cue() : 0 }

    func sampleOutput() -> (level: Double, speaking: Bool) {
        guard let player = audio, player.isPlaying else { return (0, systemSpeaking) }
        let now = VoiceLevel.now
        let position = player.currentTime
        if position != lastPosition {
            lastPosition = position
            lastProgress = now
        }
        guard position > 0, now >= lastProgress, now - lastProgress < 180,
              player.numberOfChannels > 0 else { return (0, false) }
        player.updateMeters()
        var energy = 0.0
        for channel in 0..<player.numberOfChannels {
            let db = Double(player.averagePower(forChannel: channel))
            if db.isFinite { energy += pow(10, min(0, db) / 10) }
        }
        let level = VoiceLevel.normalized(rms: sqrt(energy / Double(player.numberOfChannels)))
        return (level, level > 0)
    }

    var busy: Bool { voice.isSpeaking || audio?.isPlaying == true }
    func stop() {
        timing.state.clear()
        lastPosition = -1
        lastProgress = 0
        voice.stopSpeaking(at:.immediate)
        audio?.stop()
        audio = nil
        boundary = 0
    }
    func speak(_ full: String, final: Bool) -> Bool {
        guard full.count >= boundary else { stop(); return false }
        let tail = full.dropFirst(boundary)
        let segment: String
        if final { segment = String(tail) }
        else if let last = tail.lastIndex(where:{ ".?!\n".contains($0) }) {
            segment = String(tail[...last])
        } else { return false }
        boundary += segment.count
        guard let text = segment.nonempty else { return false }
        StudioFeedback.shared.prioritize(self)
        timing.state.arm()
        let phrase = AVSpeechUtterance(string:text)
        if !deviceVoice.isEmpty { phrase.voice = AVSpeechSynthesisVoice(identifier:deviceVoice) }
        voice.speak(phrase)
        return true
    }
    func play(_ data: Data) throws {
        stop()
        let output = try AVAudioPlayer(data:data)
        output.isMeteringEnabled = true
        StudioFeedback.shared.prioritize(self)
        guard output.play() else { throw StudioError.issue("Audio output is unavailable.") }
        audio = output
    }
}

/// The tap callback runs on the audio thread, never on the main actor.
/// SFSpeechAudioBufferRecognitionRequest accepts append calls from that tap.
private final class DictationSink: @unchecked Sendable {
    let request = SFSpeechAudioBufferRecognitionRequest()
    let levels = VoiceLevel()
    func append(_ buffer: AVAudioPCMBuffer) {
        levels.publish(VoiceLevel.pcm(buffer))
        request.append(buffer)
    }
}

@MainActor @Observable
final class LocalMicrophone {
    private(set) var recording = false
    private(set) var preparing = false
    @ObservationIgnored private var speech: SFSpeechRecognitionTask?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var sink: DictationSink?
    @ObservationIgnored private var identity = UUID()

    func sampleInput() -> Double { sink?.levels.sample() ?? 0 }
    func clearLevels() { sink?.levels.clear() }

    func stop() {
        identity = UUID()
        clearLevels()
        if let engine {
            engine.inputNode.removeTap(onBus:0)
            engine.stop()
        }
        sink?.request.endAudio()
        speech?.cancel()
        speech = nil
        engine = nil
        sink = nil
        recording = false
        preparing = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        #endif
    }

    private nonisolated static func attach(_ input: AVAudioInputNode, format: AVAudioFormat, sink: DictationSink) throws {
        try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            sink.append(AVAudioPCMBuffer(copying: buffer))
        }
    }

    private nonisolated static func recognize(_ recognizer: SFSpeechRecognizer, sink: DictationSink,
          output: @escaping @MainActor @Sendable (String, Bool, String?) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with:sink.request) { result, error in
            let words = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal ?? false
            let issue = error?.localizedDescription
            Task { @MainActor in output(words, final, issue) }
        }
    }

    // Speech can deliver a decision on a system queue. A callback created
    // inside a MainActor method can otherwise inherit main-queue isolation.
    nonisolated static func awaitSpeechDecision(
        _ submit: @Sendable (@escaping @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void) -> Void
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            submit { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    nonisolated static func speechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await awaitSpeechDecision { @Sendable answer in
                SFSpeechRecognizer.requestAuthorization(answer)
            }
        default: return false
        }
    }

    nonisolated static func audioPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func start(_ receive: @escaping @MainActor @Sendable (String,Bool,String?) -> Void) async throws {
        stop()
        let current = identity
        preparing = true
        StudioFeedback.shared.prioritize(self)
        defer { if identity == current { preparing = false } }
        guard Bundle.main.object(forInfoDictionaryKey:"NSMicrophoneUsageDescription") != nil else {
            throw StudioError.issue("Run the Agency app bundle to use its microphone permissions.")
        }
        let permission = await Self.speechPermission()
        guard current == identity, !Task.isCancelled else { return }
        guard permission else {
            throw StudioError.issue("Allow Agency in Privacy & Security → Speech Recognition or type your request.")
        }
        let allowed = await Self.audioPermission()
        guard current == identity, !Task.isCancelled else { return }
        guard allowed else {
            throw StudioError.issue("Allow Agency in Privacy & Security → Microphone or type your request.")
        }
        guard let recognizer = SFSpeechRecognizer(locale:.current), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            throw StudioError.issue("On-device recognition isn’t available for your current language. Type your request or enable on-device dictation in Settings.")
        }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.defaultToSpeaker,.allowBluetoothHFP])
        try session.setActive(true)
        #endif
        let audio = AVAudioEngine()
        let input = audio.inputNode
        // Echo cancellation must be active before installing the tap.
        try input.setVoiceProcessingEnabled(true)
        let format = input.outputFormat(forBus:0)
        guard format.sampleRate > 0 && format.channelCount > 0 else { throw StudioError.issue("No active microphone input.") }
        let pipe = DictationSink()
        pipe.request.requiresOnDeviceRecognition = true
        pipe.request.shouldReportPartialResults = true
        pipe.request.addsPunctuation = true
        pipe.request.taskHint = .dictation
        try Self.attach(input, format: format, sink: pipe)
        engine = audio
        sink = pipe
        speech = Self.recognize(recognizer,sink:pipe) { [weak self] words, final, issue in
            guard let self, self.identity == current else { return }
            if final || issue != nil { self.stop() }
            receive(words,final,issue)
        }
        audio.prepare()
        do { try audio.start(); recording = true }
        catch { stop();throw error }
    }
}

@Observable @MainActor
final class DirectorCall {
    enum Output: String, CaseIterable { case device = "This device", office = "Office voice", muted = "Text only" }
    var settings: SpeechSettings?
    var fast = "local"
    var deep = ""
    var output = Output.device
    var words = ""
    var heldDraft = ""
    @ObservationIgnored var automaticRoute: (@MainActor (DirectorCall) -> Bool)?
    var fastText = ""
    var deepText = ""
    var fastDone = false
    var deepDone = false
    var firstMs: Int?
    var deepMs: Int?
    var transcript: [VoiceEvent] = []
    var revision: Int?
    var previousRequest = ""
    var problem: String?
    var active = false
    var loading = false
    var handsFree = false
    // Wake the presentation only for actual playback scheduling or stop.
    // Per-frame audio measurements stay outside Observation.
    private(set) var playbackChange = 0
    var playbackBusy: Bool { audio.busy }
    let mic = LocalMicrophone()
    @ObservationIgnored private let audio = Playback()
    @ObservationIgnored private var turn: Task<Void,Never>?
    @ObservationIgnored private var render: Task<Void,Never>?
    @ObservationIgnored private var pauseDetector: Task<Void,Never>?
    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var voiceRevision: Int?
    @ObservationIgnored private var routing: StudioAPI?
    @ObservationIgnored private var room = ""
    @ObservationIgnored private var job: String?

    var assigned: String { settings?.assignments["director.lead"] ?? settings?.voice ?? "local:default" }
    var draft: String { words.nonempty ?? previousRequest }
    func hosted(in state: OfficeState) -> Bool {
        state.profile(fast)?.local != true || (!deep.isEmpty && state.profile(deep)?.local != true)
        || (output == .office && !assigned.hasPrefix("local:"))
    }

    func localRoute(in state: OfficeState) -> Bool {
        !hosted(in: state) && VoiceTurn.canAutomate(fast: fast, deep: deep, in: state)
    }

    /// A deliberate, call-scoped selection. Listening still requires a phone tap.
    func useLocalForCall(_ id: String, in state: OfficeState) -> Bool {
        guard !loading, !active, !mic.recording, !mic.preparing, !playbackBusy,
              VoiceTurn.canAutomate(fast: id, deep: "", in: state) else { return false }
        let previous = (fast, deep, output)
        fast = id
        deep = ""
        if output == .office && !assigned.hasPrefix("local:") { output = .device }
        // Recheck room access, revocation, foreground state and the live model list.
        guard automaticRoute?(self) == true else {
            (fast, deep, output) = previous
            return false
        }
        problem = nil
        handsFree = true
        return true
    }

    func prepare(api: StudioAPI, context: TalkContext, roomID: String, preferredModel: String = "local",
                 setup: SetupPreferences? = nil) async {
        stop()
        routing = api
        room = roomID
        job = context.job
        loading = true
        defer { loading = false }
        let local = token
        do {
            let prefs = try await api.voiceSettings()
            guard token == local else { return }
            settings = prefs
            fast = prefs.fast.nonempty ?? preferredModel.nonempty ?? "local"
            deep = prefs.deep
            if let setup {
                let provider = String(assigned.prefix { $0 != ":" })
                let canUseOffice = prefs.providers.contains { $0.id == provider && $0.ready && $0.tts }
                output = setup.usesOffice() && canUseOffice ? .office : .device
                audio.deviceVoice = setup.speaker()
            }
            await history()
        } catch { problem = error.localizedDescription }
    }

    func history() async {
        guard let routing,!room.isEmpty else { return }
        let stamp = token
        do {
            let log: Transcript = try await routing.fetch("voice/transcript",query:[.init(name:"room",value:room),.init(name:"session",value:"director")])
            guard stamp == token,log.room == room else { return }
            revision = log.revision
            transcript = log.events.filter { $0.kind != "done" }
        } catch { if stamp == token { problem = error.localizedDescription } }
    }

    /// Pull-only, per-call measurements. No observable writes during drawing.
    /// System speech can be speaking with output == 0 because it owns its PCM.
    func sampleLevels() -> (input: Double, output: Double, speaking: Bool) {
        let output = audio.sampleOutput()
        return (mic.sampleInput(), output.level, output.speaking)
    }

    /// A separate real word-onset indicator for the on-device synthesizer.
    /// Never substitute this for an output level.
    func sampleWordCue() -> Double { audio.sampleWordCue() }

    func cut(keepingReply: Bool = false) {
        playbackChange &+= 1
        mic.clearLevels()
        token = UUID()
        turn?.cancel();turn = nil
        render?.cancel();render = nil
        let shouldInvalidate = active || audio.busy
        audio.stop()
        if shouldInvalidate, let voiceRevision, let routing {
            struct Interruption: Encodable { let room: String; let job: String?; let revision: Int }
            let value = Interruption(room:room,job:job,revision:voiceRevision)
            Task {
                let _: [String:Int]? = try? await routing.fetch("voice/interrupt",body:JSONEncoder().encode(value))
            }
        }
        self.voiceRevision = nil
        if shouldInvalidate && !keepingReply {
            fastText = ""; deepText = ""
            fastDone = false; deepDone = false
        }
        active = false
    }
    func muteMic() {
        pauseDetector?.cancel()
        pauseDetector = nil
        mic.stop()
    }
    func stop(keepingReply: Bool = false) {
        handsFree = false
        muteMic()
        cut(keepingReply: keepingReply)
        if words.trimmed.isEmpty, !heldDraft.isEmpty {
            words = heldDraft
            heldDraft = ""
        }
    }

    func listen() async {
        if mic.recording || mic.preparing { muteMic();return }
        problem = nil
        if handsFree {
            StudioFeedback.shared.prioritize(self)
            guard automaticRoute?(self) == true else {
                handsFree = false
                problem = "Choose ready local profiles before using automatic turns."
                return
            }
            if !words.trimmed.isEmpty {
                guard heldDraft.isEmpty else {
                    handsFree = false
                    problem = "Review your two drafts before starting a new voice turn."
                    return
                }
                heldDraft = words
                words = ""
            }
        }
        let before = words
        do {
            try await mic.start { [weak self] spoken, final, error in
                guard let self else { return }
                if let error {
                    self.handsFree = false
                    self.problem = error
                    self.pauseDetector?.cancel()
                    return
                }
                guard !spoken.trimmed.isEmpty else { return }
                if self.active || self.audio.busy { self.cut() }
                self.words = [before.nonempty,spoken].compactMap { $0 }.joined(separator:" ")
                self.pauseDetector?.cancel()
                if self.handsFree {
                    self.pauseDetector = Task { [weak self] in
                        if !final { try? await Task.sleep(for:.milliseconds(950)) }
                        guard !Task.isCancelled, let self, self.handsFree else { return }
                        self.mic.stop()
                        self.ask(automatically: true)
                        if self.handsFree { await self.listen() }
                    }
                }
            }
        } catch {
            mic.stop();handsFree = false;problem = error.localizedDescription
        }
    }

    func ask(automatically: Bool = false) {
        if automatically && (!handsFree || automaticRoute?(self) != true) {
            stop(keepingReply: true)
            problem = "The local route changed. Review this turn before sending."
            return
        }
        guard let routing,let prompt = words.nonempty, !room.isEmpty, revision != nil else { return }
        cut()
        let anchor = token
        let input = VoiceTurn(room:room,text:prompt,fast:fast,deep:deep,job:job,revision:revision,
                              localOnly: automatically ? true : nil)
        active = true; fastDone = false; deepDone = false;fastText = "";deepText = ""
        if output != .muted { StudioFeedback.shared.prioritize(self) }
        firstMs = nil; deepMs = nil; problem = nil
        words = ""
        previousRequest = prompt
        turn = Task { [weak self] in
            guard let self else { return }
            do {
                try await routing.streamTurn(input) { [weak self] event in
                    guard let self,self.token == anchor else { return }
                    self.receive(event)
                }
            } catch {
                guard self.token == anchor else { return }
                self.audio.stop()
                self.render?.cancel()
                self.handsFree = false
                self.muteMic()
                self.problem = error.localizedDescription
                if self.words.isEmpty { self.words = prompt }
            }
            guard self.token == anchor else { return }
            self.active = false
            await self.history()
        }
    }

    private func receive(_ event: VoiceEvent) {
        if event.kind == "transcript" {
            revision = event.revision
            voiceRevision = event.revision
            return
        }
        guard event.revision == voiceRevision else { return }
        if event.kind == "stale" {
            cut()
            problem = "A newer turn replaced this response. Refresh the conversation before continuing."
            return
        }
        if event.kind == "error" {
            if event.lane != "deep" { audio.stop();render?.cancel() }
            problem = event.text
            return
        }
        guard event.kind == "final" || event.kind == "delta" else { return }
        let done = event.kind == "final"
        if event.lane == "deep" {
            deepText = done ? event.text : deepText+event.text
            deepDone = done
            if done { deepMs = event.latencyMs }
        } else {
            firstMs = firstMs ?? event.latencyMs
            fastText = done ? event.text : fastText+event.text
            fastDone = done
            if output == .device, audio.speak(fastText,final:done) { playbackChange &+= 1 }
            if output == .office,done,let routing {
                let input = SpeechRequest(voice:assigned,text:fastText,room:room,session:"director",revision:event.revision)
                let anchor = token
                render = Task { [weak self] in
                    do {
                        let data = try await routing.spoken(input)
                        guard let self,self.token == anchor,!Task.isCancelled else { return }
                        try self.audio.play(data)
                        self.playbackChange &+= 1
                    } catch {
                        if self?.token == anchor { self?.problem = error.localizedDescription }
                    }
                }
            }
        }
    }
}
