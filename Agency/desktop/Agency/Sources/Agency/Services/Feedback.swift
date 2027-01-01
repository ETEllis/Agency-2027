import SwiftUI
import AudioToolbox
#if os(iOS)
import UIKit
import AVFAudio
#else
import AppKit
#endif

enum StudioCue: String, CaseIterable, Sendable {
    case select, mode = "switch", send, lift, dock, step, review, complete, attention

    var title: String {
        switch self {
        case .select: "Selection"
        case .mode: "Change view"
        case .send: "Request accepted"
        case .lift: "Pick up"
        case .dock: "Hang up"
        case .step: "Time step"
        case .review: "Decision ready"
        case .complete: "Work complete"
        case .attention: "Work failed"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .step: 0.084
        case .complete, .review, .attention: 0.9
        case .select, .mode: 0.12
        default: 0.24
        }
    }

    static func accepted(_ action: String) -> StudioCue? {
        switch action {
        case "run", "branch", "message", "handoff", "revise", "challenge", "wake": .send
        case "switch", "localOnly": .mode
        default: nil
        }
    }
}

/// Keep a receipt only for events witnessed here. A late snapshot, foreground
/// catch-up or reconnect advances the baseline silently. Hidden work never
/// produces a cue just because the user gained access to a room.
struct FeedbackReceipts {
    private var revision: Int?
    private var knownRooms: Set<String> = []
    private var working: Set<String> = []
    private var decisions: Set<String> = []
    private var outcomes: Set<String> = []

    mutating func accept(_ state: OfficeState, continuous: Bool) -> StudioCue? {
        if let revision, state.rev <= revision { return nil }
        let live = revision != nil && continuous
        revision = state.rev
        var cue: StudioCue?
        var active: Set<String> = []
        for job in state.jobs where !job.id.isEmpty {
            if !job.finished { active.insert(job.id); continue }
            guard job.status == "done" || job.status == "failed" else { continue }
            let receipt = "\(job.id)/\(job.revision)/\(job.status)"
            guard outcomes.insert(receipt).inserted, live, working.contains(job.id) else { continue }
            if job.status == "failed" { cue = .attention }
            else if cue == nil { cue = .complete }
        }
        for item in state.decisions where !item.id.isEmpty {
            guard decisions.insert(item.id).inserted, live, item.status == "pending",
                  knownRooms.contains(item.room) || working.contains(item.job) else { continue }
            if cue != .attention { cue = .review }
        }
        working = active
        knownRooms = Set(state.rooms.map(\.id))
        return cue
    }
}

struct FeedbackDelivery: Equatable, Sendable {
    var sound = false
    var haptic = false
    static let quiet = Self()
}

/// All callers share a single monotonic clock. Nothing is queued to play when
/// quiet mode, speech, backgrounding or throttling ends.
struct FeedbackGate {
    private var last: [StudioCue: TimeInterval] = [:]
    private var previous = -TimeInterval.infinity

    mutating func take(_ cue: StudioCue, at now: TimeInterval, active: Bool, voice: Bool,
                       sounds: Bool, haptics: Bool, audioAllowed: Bool,
                       preview: Bool = false) -> FeedbackDelivery {
        guard active, !voice, now.isFinite,
              now - previous >= 0.060, now - (last[cue] ?? -.infinity) >= cue.interval else { return .quiet }
        // A handset tap may open the microphone immediately. Keep its sound
        // available for an explicit preview without playing it into dictation.
        let audible = sounds && audioAllowed && (cue != .lift || preview)
        let delivery = FeedbackDelivery(sound: audible, haptic: haptics)
        guard delivery != .quiet else { return .quiet }
        previous = now
        last[cue] = now
        return delivery
    }
}

@MainActor
protocol VoicePriority: AnyObject {
    var holdsAudio: Bool { get }
}

extension LocalMicrophone: VoicePriority {
    var holdsAudio: Bool { preparing || recording }
}
extension Playback: VoicePriority {
    var holdsAudio: Bool { busy }
}
extension DirectorCall: VoicePriority {
    var holdsAudio: Bool { handsFree || (active && output != .muted) }
}

@MainActor
final class StudioFeedback {
    static let shared = StudioFeedback()
    nonisolated static let soundsKey = "agency.feedback.sounds"
    nonisolated static let hapticsKey = "agency.feedback.haptics"
    private init() {}

    private struct Voice {
        weak var source: (any VoicePriority)?
    }
    private var voices: [ObjectIdentifier: Voice] = [:]
    private var windows: Set<UUID> = []
    private var lastContact: TimeInterval?
    private var receipts = FeedbackReceipts()
    private var gate = FeedbackGate()
    private var playing: (id: SystemSoundID, generation: UUID)?
    #if os(iOS)
    private weak var target: UIWindow?
    private var selection: UISelectionFeedbackGenerator?
    private var impact: UIImpactFeedbackGenerator?
    private var notification: UINotificationFeedbackGenerator?
    #endif

    private var foreground: Bool {
        guard !windows.isEmpty else { return false }
        #if os(iOS)
        return UIApplication.shared.applicationState == .active
        #else
        return NSApp?.isActive == true
        #endif
    }

    private var audioAllowed: Bool {
        #if os(iOS)
        // Never activate, change or restore a session for a UI sound.
        let session = AVAudioSession.sharedInstance()
        return !session.secondaryAudioShouldBeSilencedHint && !session.isOtherAudioPlaying
            && !UIAccessibility.isVoiceOverRunning
        #else
        return !NSWorkspace.shared.isVoiceOverEnabled
        #endif
    }

    func window(_ id: UUID, active: Bool) {
        if active { windows.insert(id) }
        else { windows.remove(id) }
        if windows.isEmpty {
            lastContact = nil
            silence()
        }
    }

    func reset(_ initial: OfficeState? = nil) {
        receipts = FeedbackReceipts()
        lastContact = nil
        silence()
        if let initial { observe(initial, connected: false) }
    }

    func observe(_ snapshot: OfficeState?, connected: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let active = foreground
        let continuous = active && connected && lastContact.map { now - $0 < 12 } == true
        lastContact = active ? now : nil
        if let snapshot, let cue = receipts.accept(snapshot, continuous: continuous) { signal(cue) }
    }

    func prioritize(_ source: any VoicePriority) {
        // Weak references cover concurrent windows and voice-library previews
        // without retaining a call or requiring a second playback timer.
        voices = voices.filter { $0.value.source != nil }
        voices[ObjectIdentifier(source)] = Voice(source: source)
        silence()
    }

    func signal(_ cue: StudioCue, preview: Bool = false) {
        guard foreground else { return }
        let defaults = UserDefaults.standard
        let sounds = defaults.object(forKey: Self.soundsKey) as? Bool ?? true
        let haptics = defaults.object(forKey: Self.hapticsKey) as? Bool ?? true
        let occupied = voices.values.contains { $0.source?.holdsAudio == true }
        let audible = sounds && !occupied && audioAllowed
        let delivery = gate.take(cue, at: ProcessInfo.processInfo.systemUptime, active: true,
                                 voice: occupied, sounds: sounds, haptics: haptics,
                                 audioAllowed: audible, preview: preview)
        #if os(macOS)
        // Trackpad feedback is reserved for direct gestures, including previews.
        let requested = preview || ![StudioCue.review, .attention, .complete].contains(cue)
        if requested && delivery.haptic { perform(cue) }
        #else
        if delivery.haptic { perform(cue) }
        #endif
        if delivery.sound { play(cue) }
    }

    /// System Sound Services honors device volume without taking ownership of
    /// the voice session. Use exactly one short, already normalized WAV.
    private func play(_ cue: StudioCue) {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "agency_" + cue.rawValue, withExtension: "wav") else { return }
        if playing != nil {
            guard cue != .step && cue != .select && cue != .mode else { return }
            silence()
        }
        var sound: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &sound) == noErr else { return }
        let token = UUID()
        playing = (sound, token)
        Self.start(sound, generation: token)
    }

    private nonisolated static func start(_ sound: SystemSoundID, generation: UUID) {
        AudioServicesPlaySystemSoundWithCompletion(sound) {
            Task { @MainActor in
                if shared.playing?.generation == generation { shared.silence() }
            }
        }
    }

    func silence() {
        guard let active = playing else { return }
        playing = nil
        _ = AudioServicesDisposeSystemSoundID(active.id)
    }

    private func perform(_ cue: StudioCue) {
        #if os(iOS)
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive && $0.keyWindow != nil })?.keyWindow else { return }
        if target !== window {
            if let selection { target?.removeInteraction(selection) }
            if let impact { target?.removeInteraction(impact) }
            if let notification { target?.removeInteraction(notification) }
            selection = UISelectionFeedbackGenerator(view: window)
            impact = UIImpactFeedbackGenerator(style: .soft, view: window)
            notification = UINotificationFeedbackGenerator(view: window)
            target = window
        }
        switch cue {
        case .select, .step, .mode: selection?.selectionChanged()
        case .complete: notification?.notificationOccurred(.success)
        case .attention: notification?.notificationOccurred(.warning)
        case .send, .lift, .dock, .review: impact?.impactOccurred(intensity: cue == .dock ? 0.30 : 0.48)
        }
        #else
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch cue {
        case .step, .select, .mode: pattern = .alignment
        case .send, .lift, .dock: pattern = .levelChange
        case .review, .complete, .attention: pattern = .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        #endif
    }
}

extension Binding where Value: Equatable {
    /// Attach only to the explicit setter. AppStorage can notify every other
    /// window of one change, and none of those observations should make noise.
    @MainActor func withCue(_ cue: StudioCue) -> Binding<Value> {
        Binding(get: { wrappedValue }, set: { value in
            guard wrappedValue != value else { return }
            wrappedValue = value
            StudioFeedback.shared.signal(cue)
        })
    }
}

struct FeedbackSettings: View {
    @AppStorage(StudioFeedback.soundsKey) private var sounds = true
    @AppStorage(StudioFeedback.hapticsKey) private var haptics = true
    var body: some View {
        Section {
            Toggle("Sounds", isOn: $sounds)
                .onChange(of: sounds) { if !sounds { StudioFeedback.shared.silence() } }
            Toggle("Haptics", isOn: $haptics)
            Menu {
                ForEach(StudioCue.allCases, id: \.self) { cue in
                    Button(cue.title) { StudioFeedback.shared.signal(cue, preview: true) }
                }
            } label: {
                Label("Preview feedback", systemImage: "waveform")
            }
            .disabled(!sounds && !haptics)
        } header: {
            Text("Sounds & Haptics")
        } footer: {
            Text("Only while Agency is active. Voice takes priority. Haptics depend on your device.")
        }
    }
}
