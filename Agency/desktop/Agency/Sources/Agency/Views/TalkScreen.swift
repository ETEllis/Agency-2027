import SwiftUI
import Combine
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The key owns the origin, even when it moves during split view or rotation.
/// Only geometry crosses the scene. No audio or draft is retained by the key.
@MainActor @Observable
final class DirectorDock {
    var bounds = CGRect.zero
    var away = false
    var connecting = false
}

struct DirectorPhoneKey: View {
    @Environment(Desk.self) private var desk
    @State private var dock = DirectorDock()
    let context: TalkContext
    let diameter: CGFloat

    private func openPanel() {
        desk.talk = TalkContext(room: context.room, job: context.job)
    }

    var body: some View {
        Button {
            if desk.talk != nil { openPanel() }
            else {
                StudioFeedback.shared.signal(.lift)
                desk.talk = TalkContext(room: context.room, job: context.job, handset: dock)
            }
        } label: {
            DirectorHandset(dock: dock, diameter: diameter, hideRim: desk.directorLifted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dock.connecting ? "Cancel Director connection" : "Talk to Director")
        .accessibilityHint("Starts a local conversation when available. Tap the strip or press Escape to return.")
        .accessibilityAction(named: "Open transcript and voice options") { openPanel() }
        .help("Local voice call · tap the strip or press Escape to return. Hold for text and voice options.")
        .contextMenu {
            Button("Director · text and transcript", systemImage: "text.bubble", action: openPanel)
        }
    }
}

private struct DirectorHandset: View {
    @Environment(\.studioInk) private var ink
    let dock: DirectorDock
    let diameter: CGFloat
    var hideRim = false

    var body: some View {
        let dark = ink.dark
        let silver = dark ? [Color(hex: 0x686D74), Color(hex: 0x393B42), Color(hex: 0x4C5157)]
                          : [Color.white, Color(hex: 0xD9DCE1), Color(hex: 0xFAFAFB)]
        ZStack {
            Circle().fill(LinearGradient(colors: silver, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.white.opacity(dark ? 0.23 : 0.78), lineWidth: 1))
                .padding(diameter * 0.065)
                .shadow(color: .black.opacity(dark ? 0.36 : 0.16), radius: 1.7, y: 1.3)
            if !dock.away && !hideRim {
                Canvas { context, size in
                    VoiceBandMesh.draw(in: &context, size: size, dark: dark,
                                       motion: VoiceBandMotion(), pose: RibbonSuspension())
                }.allowsHitTesting(false)
            }
            if dock.connecting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "phone")
                    .font(.system(size: max(17, diameter * 0.35), weight: .semibold))
                    .foregroundStyle(dark ? Color.white : Color(hex: 0x282C32))
            }
        }
        .frame(width: diameter, height: diameter)
        .background(Circle().fill(ink.line.shadow(.inner(color: .black.opacity(0.38), radius: 2, y: 1))))
        .contentShape(.circle)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(DirectorStage.space))
        } action: { bounds in
            if !bounds.isEmpty { dock.bounds = bounds }
        }
    }
}

/// A scene-local probe also catches native modals which aren't represented in
/// the office router. It never searches other scenes or reads their contents.
@MainActor
private final class DirectorWindow {
    #if os(iOS)
    weak var view: UIView?
    var covered: Bool {
        guard let window = view?.window else { return true }
        return window.isHidden || window.rootViewController?.presentedViewController != nil
    }
    #else
    weak var view: NSView?
    var covered: Bool {
        guard let window = view?.window else { return true }
        return !window.isVisible || window.isMiniaturized || window.attachedSheet != nil
    }
    #endif
}

#if os(iOS)
private struct DirectorWindowProbe: UIViewRepresentable {
    let target: DirectorWindow
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        target.view = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#else
private struct DirectorWindowProbe: NSViewRepresentable {
    let target: DirectorWindow
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        target.view = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif

struct DirectorStage: Equatable, Sendable {
    static let space = "Agency.Director.window"
    let size: CGSize
    let panel: CGSize
    let compact: Bool
    let radius: CGFloat

    init(size: CGSize, accessible: Bool) {
        self.size = size
        let narrow = size.width < 620
        let inset: CGFloat = narrow || size.height < 480 ? 6 : 16
        panel = CGSize(width: max(0, min(620, size.width - 2 * inset)),
                       height: max(0, min(710, size.height - 2 * inset)))
        compact = accessible || size.height < 465
        radius = narrow ? 25 : 28
    }

    func placement(origin: CGRect, lift: CGFloat) -> CGRect {
        let view = CGRect(origin: .zero, size: size)
        let home = origin.intersects(view) ? origin : CGRect(x: size.width / 2 - 22,
                                                           y: max(0, size.height - 64), width: 44, height: 44)
        let upright = size.height > size.width * 1.18
        let height = min(235, size.width / (upright ? 2.24 : 1.83), size.height * 0.46)
        let width = height * 1.78
        let w = home.width + (width - home.width) * lift
        let h = home.height + (height - home.height) * lift
        let centerX = home.midX + (size.width * 0.5 - home.midX) * lift
        let centerY = home.midY + (size.height * (upright ? 0.265 : 0.46) - home.midY) * lift
        return CGRect(x: centerX - 0.5 * w, y: centerY - 0.5 * h, width: w, height: h)
    }
}

struct TalkScreen: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    @Environment(\.scenePhase) private var phase
    let context: TalkContext
    @State private var call = DirectorCall()
    @State private var confirmSpeech = false
    @State private var confirmAction = false
    @State private var team = "director"
    @State private var revised = ""
    @State private var editingBrief = false
    @State private var displayOptions = false
    @State private var expectedRevision = 0
    @Binding var modalDirector: UUID?
    @State private var floating = false
    @State private var requestMic = false
    @State private var panelDock = DirectorDock()
    @State private var launchDock: DirectorDock?
    @State private var reviewing = false
    @State private var forcePanel = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var window = DirectorWindow()
    @Environment(\.appearsActive) private var front
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var composerPlacement: Bool?
    @FocusState private var typing: Bool
    @AccessibilityFocusState private var dockFocus: Bool
    private var still: Bool { reduceMotion || lowPower }
    private var room: String {
        context.room ?? (studio.state.room("desk") != nil ? "desk" : studio.state.rooms.first?.id ?? "")
    }
    private var job: Job? { context.job.flatMap(studio.state.job) }
    private var revising: Bool { job.map { !$0.finished } ?? false }
    private var hosted: Bool { call.hosted(in:studio.state) }
    private var direct: Bool { (context.direct || launchDock != nil) && !reviewing }
    private var visible: Bool { !floating && !direct }
    private var dock: DirectorDock { direct ? (launchDock ?? context.handset ?? panelDock) : panelDock }
    private var canListen: Bool { !room.isEmpty && !call.mic.preparing && !requestMic && !call.loading }
    private var returnHint: String { "Tap the floating strip or press Escape to return." }

    var body: some View {
        GeometryReader { space in
            let stage = DirectorStage(size: space.size, accessible: typeSize.isAccessibilitySize)
            ZStack {
                // Only the paper and scrim fold away. The same call, editor,
                // scroll position and single canvas live through the flight.
                Color.black.opacity(visible ? (ink.dark ? 0.44 : 0.20) : 0)
                    .ignoresSafeArea()
                    .onTapGesture { if visible { close() } }
                    .allowsHitTesting(visible)
                    .accessibilityHidden(true)
                    .animation(still ? nil : .easeInOut(duration: 0.16), value: visible)
                panel(stage)
                    .frame(width: stage.panel.width, height: stage.panel.height)
                    .background(ink.paper)
                    .clipShape(.rect(cornerRadius: stage.radius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: stage.radius, style: .continuous)
                            .strokeBorder(ink.printInk.opacity(ink.strong ? 0.36 : 0.09), lineWidth: 0.7)
                    }
                    .shadow(color: .black.opacity(ink.dark ? 0.48 : 0.20), radius: 24, y: 10)
                    .scaleEffect(x: visible ? 1 : 0.955, y: visible ? 1 : 0.73, anchor: .bottom)
                    .opacity(visible ? 1 : 0)
                    .animation(still ? nil : .smooth(duration: 0.18), value: visible)
                    .disabled(!visible)
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)
                DirectorRibbon(call: call, stage: stage, window: window, dock: dock,
                               covered: editingBrief, reduced: still, floating: $floating,
                               stop: stopAudio, landed: landed)
                if direct && !floating && !dock.away {
                    Button("Cancel connection", action: stopAudio)
                        .keyboardShortcut(.cancelAction)
                        .frame(width: 1, height: 1).clipped().opacity(0)
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .background { DirectorWindowProbe(target: window).frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true) }
        .accessibilityAction(.escape) { if visible { close() } else { stopAudio() } }
        .task { await open() }
        .task(id: requestMic) {
            guard requestMic else { return }
            defer { requestMic = false }
            guard !Task.isCancelled, canStart else { return }
            await call.listen()
        }
        .onChange(of: visible, initial: true) { _, up in
            if up { modalDirector = context.id }
            else if modalDirector == context.id { modalDirector = nil }
            if !up { typing = false }
            dockFocus = up
        }
        .onDisappear {
            desk.directorLifted = false
            call.automaticRoute = nil
            call.stop()
            dock.away = false
            dock.connecting = false
            if modalDirector == context.id { modalDirector = nil }
        }
        .onChange(of: context.id) {
            forcePanel = true
            stopAudio()
            if visible { modalDirector = context.id }
        }
        .onChange(of: desk.currentDestination) { close() }
        .onChange(of: desk.area) { close() }
        .onChange(of: room) { close() }
        .onChange(of: studio.state.room(room)?.id) { _, id in if id == nil { close() } }
        .onChange(of: studio.notice?.id) { _, id in if id != nil { stopAudio() } }
        .onChange(of: phase) {
            if phase == .background || (phase == .inactive && !call.mic.preparing) { stopAudio() }
            if phase == .active && !call.active && !call.loading { Task { await call.history() } }
        }
        .onChange(of: front) {
            if !front && !call.mic.preparing && !call.loading { stopAudio() }
        }
        .onChange(of: studio.online) { _, up in
            if !up { stopAudio() }
            else { Task { await call.history() } }
        }
        .onChange(of: call.localRoute(in: studio.state)) { _, local in
            if !local && call.handsFree {
                call.problem = "The local route changed. Review this turn before sending."
                stopAudio()
            }
        }
        .onChange(of: call.problem) { _, issue in
            if issue != nil && (floating || call.handsFree) { stopAudio() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        .confirmationDialog("Use hosted voice or reasoning?",isPresented:$confirmSpeech) {
            Button("Send this turn") { call.ask() }
        } message: { Text("The selected profiles may receive your request and room context. Provider charges can apply.") }
        .sheet(isPresented:$editingBrief) { editSheet.editorSheet() }
    }

    private var canStart: Bool {
        front && phase == .active && !editingBrief && desk.talk?.id == context.id && !window.covered
    }

    private func open() async {
        launchDock = context.handset
        launchDock?.connecting = true
        defer { launchDock?.connecting = false }
        let selectedRoom = room
        let selectedJob = context.job
        call.automaticRoute = { [weak studio, weak window] call in
            guard let studio, studio.online, !studio.device.revoked, studio.notice == nil,
                  window?.covered == false, studio.state.room(selectedRoom) != nil,
                  studio.owner || studio.device.rooms.contains(selectedRoom),
                  call.revision != nil, call.settings != nil else { return false }
            if let selectedJob, studio.state.job(selectedJob)?.room != selectedRoom { return false }
            return call.localRoute(in: studio.state)
        }
        team = job?.preset ?? studio.state.room(context.room ?? "")?.preset ?? desk.selectedTeam
        if context.room == nil && !direct { call.words = desk.intent }
        await resume()
        guard !Task.isCancelled, desk.talk?.id == context.id, direct else { return }
        guard canStart, call.problem == nil, call.automaticRoute?(call) == true else {
            if call.problem == nil {
                call.problem = hosted
                    ? "Review each turn before it goes to a hosted provider. Dictate or type, then choose Ask."
                    : "Choose ready local profiles for automatic turns, or review a request here."
            }
            reviewing = true
            return
        }
        // Direct calls start with fresh speech. The main brief is never copied
        // into an automatically submitted request.
        call.handsFree = true
        await call.listen()
        if !call.mic.recording && !call.active && !call.mic.preparing { reviewing = true }
    }

    private func listen() {
        guard canListen, visible else { return }
        StudioFeedback.shared.signal(.lift)
        typing = false
        requestMic = true
    }

    private func stopAudio() {
        requestMic = false
        call.stop(keepingReply: true)
        floating = false
        if !dock.away { landed() }
    }

    private func landed() {
        dock.connecting = false
        guard direct else { return }
        if forcePanel || call.problem != nil || !call.words.trimmed.isEmpty ||
            (!call.previousRequest.isEmpty && !call.fastDone) {
            reviewing = true
            launchDock = nil
        } else { close() }
    }

    private func close() {
        call.stop()
        if desk.talk?.id == context.id { desk.talk = nil }
    }

    private func panel(_ stage: DirectorStage) -> some View {
        // Keep the same text field mounted when the software keyboard changes
        // the proposed height, even as it crosses a layout threshold.
        let compact = composerPlacement ?? stage.compact
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("Close", action: close).keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Spacer()
                Text("Director").font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Refresh transcript", systemImage: "arrow.clockwise") {
                    Task {
                        if call.settings == nil { await resume() }
                        else { await call.history() }
                    }
                }
                .labelStyle(.iconOnly).buttonStyle(.glass)
                .disabled(call.loading || call.active || call.mic.preparing || call.mic.recording)
            }
            .padding(.horizontal, 16).frame(height: 56)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    conversation
                    if compact { composer }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            if !compact { composer }
        }
        .onChange(of: typing) { _, active in composerPlacement = active ? stage.compact : nil }
    }

    private var conversation: some View {
        @Bindable var line = call
        return VStack(alignment:.leading,spacing:18) {
            status
            if !call.heldDraft.isEmpty {
                Text("Saved draft").font(.headline)
                Text(call.heldDraft).textSelection(.enabled)
                Button("Use saved draft") {
                    let current = call.words
                    call.words = call.heldDraft
                    call.heldDraft = current
                }
            }
            DisclosureGroup("Voice and reasoning",isExpanded:$displayOptions) {
                VStack(alignment:.leading,spacing:9) {
                    ModelPicker(selected:$line.fast,label:"Speak")
                    ModelPicker(selected:$line.deep,inherit:true,label:"Review",empty:"Off")
                    Picker("Output",selection:$line.output) {
                        ForEach(DirectorCall.Output.allCases,id:\.rawValue) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }
                    if call.output == .office {
                        Text(call.assigned).font(.caption.monospaced())
                    }
                    Text("Dictation uses this device. The office receives your text. Automatic turns are available with local models and local voices.")
                        .font(.footnote).foregroundStyle(ink.muted)
                }.padding(.vertical,9)
                    .disabled(call.active || call.mic.recording)
            }
            if let issue = call.problem {
                Text(issue).foregroundStyle(ink.warning).textSelection(.enabled)
            }
            if !call.localRoute(in: studio.state), call.revision != nil, call.settings != nil,
               let model = VoiceTurn.localOption(preferring: call.fast, in: studio.state) {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Use local for this call", systemImage: "phone") {
                        guard canStart, !requestMic else { return }
                        if !call.useLocalForCall(model.id, in: studio.state) {
                            call.problem = "This local call is unavailable. Check your connection and model."
                        }
                    }
                    .buttonStyle(.glass).controlSize(.large)
                    .disabled(!studio.online || call.active || call.mic.recording || !canListen)
                    Text("\(model.name.nonempty ?? model.id) · Hands-free with review off. Tap the phone to start.")
                        .font(.footnote).foregroundStyle(ink.muted)
                }
            }
            if !call.previousRequest.isEmpty {
                Text(call.previousRequest).textSelection(.enabled).font(.headline)
            }
            if !call.fastText.isEmpty {
                reply("Director",call.fastText,call.fastDone ? "Spoken answer" : "Provisional",call.firstMs)
            }
            if !call.deepText.isEmpty {
                reply("Review",call.deepText,call.deepDone ? "Advisory review" : "Checking",call.deepMs)
            }
            if call.active { ProgressView("Listening for the team…") }
            DisclosureGroup("Transcript · \(call.transcript.count)") {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(call.transcript) { event in
                        VStack(alignment:.leading,spacing:4) {
                            Text("\(event.revision) · \(event.lane.nonempty ?? event.kind) · \(event.at.shortTime)").font(.caption).foregroundStyle(ink.muted)
                            Text(event.text).textSelection(.enabled)
                        }
                    }
                }.padding(.vertical,8)
            }
            if !call.draft.trimmed.isEmpty {
                Button(revising ? "Review revised brief" : "Turn into an assignment",systemImage:"arrow.up.right") {
                    call.stop()
                    expectedRevision = job?.revision ?? 0
                    revised = call.draft
                    editingBrief = true
                }.disabled(!studio.canSubmit)
            }
        }.padding(18).frame(maxWidth:760,alignment:.leading).frame(maxWidth:.infinity)
    }
    private func reply(_ role: String, _ words: String, _ state: String, _ ms: Int?) -> some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(role).font(.headline)
                Spacer()
                Text([state,ms.map { "\($0) ms" }].compactMap { $0 }.joined(separator:" · "))
                    .font(.caption.monospacedDigit()).foregroundStyle(ink.relay)
            }
            Text(words).textSelection(.enabled).lineSpacing(3)
        }
    }

    private var status: some View {
        HStack(alignment:.center,spacing:13) {
            Mark(size:42)
            VStack(alignment:.leading,spacing:4) {
                Text(studio.state.room(room)?.name ?? "Choose a room").font(.title3.weight(.semibold))
                Text("\(studio.state.host) · \(call.fast)" + (call.deep.isEmpty ? "" : " + \(call.deep)"))
                    .font(.caption.monospaced()).foregroundStyle(ink.muted)
            }
        }
    }
    private var composer: some View {
        @Bindable var line = call
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Toggle("Hands-free",isOn:$line.handsFree).toggleStyle(.switch)
                    .disabled(!call.localRoute(in: studio.state) || call.active || call.mic.recording || call.revision == nil)
                Spacer()
                Button("Interrupt",systemImage:"stop.fill",action:stopAudio)
                    .buttonStyle(.bordered).accessibilityHint("Stops dictation, playback and this reply")
            }
            HStack {
                Button(action: listen) {
                    DirectorHandset(dock: panelDock, diameter: 46)
                }
                .buttonStyle(.plain).disabled(!canListen)
                .accessibilityLabel("Listen to a voice request")
                .accessibilityHint(returnHint).accessibilityFocused($dockFocus)
                .help(returnHint)
                TextField(call.mic.recording ? "Listening…" : "Talk or type",text:$line.words,axis:.vertical)
                    .lineLimit(1...5).textFieldStyle(.roundedBorder).focused($typing)
                Button("Ask") {
                    call.muteMic()
                    if hosted { confirmSpeech = true } else { call.ask() }
                }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(call.words.trimmed.isEmpty || call.revision == nil || !studio.online || room.isEmpty)
            }
            if call.handsFree {
                Text("Tap the phone. Each pause sends a turn to local profiles. " + returnHint).font(.footnote)
            } else {
                Text("You confirm assignments. " + returnHint).font(.footnote).foregroundStyle(ink.muted)
            }
        }.padding(16).background(.regularMaterial)
    }
    private var editSheet: some View {
        NavigationStack {
            Form {
                if revising,let job {
                    Section("Current") { Text(job.brief) }
                    if expectedRevision != job.revision { Text("The brief changed on another device. Review it again.").foregroundStyle(ink.warning) }
                } else { TeamPicker(selected:$team) }
                Section(revising ? "Replacement brief" : "Complete brief") {
                    TextField("Assignment",text:$revised,axis:.vertical).lineLimit(4...12)
                }
                LabeledContent("Room",value:studio.state.room(room)?.name ?? room)
                LabeledContent("Profile",value:revising ? job?.model ?? "" : call.fast)
            }.formStyle(.grouped).navigationTitle(revising ? "Revise brief" : "Assign work").inlineTitle()
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("Back") { editingBrief = false } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button(revising ? "Revise" : "Assign") { confirmAction = true }
                            .disabled(!studio.canSubmit || revised.trimmed.isEmpty || expectedRevision != (job?.revision ?? 0))
                    }
                }
                .confirmationDialog("Send this brief to the team?",isPresented:$confirmAction) {
                    Button("Send assignment") { Task { await dispatch() } }
                } message:{ Text(studio.state.localOnly ? "Your team will start work on the host." : "Hosted calls may incur usage charges.") }
        }
    }
    private func dispatch() async {
        let action: OfficeAction
        if revising,let job { action = .init(action:"revise",job:job.id,brief:revised.trimmed,version:expectedRevision) }
        else { action = .init(action:"run",room:room,preset:team,model:call.fast,brief:revised.trimmed) }
        guard let reply = await studio.submit(action) else { return }
        editingBrief = false
        close()
        desk.select(job:reply.id)
    }
    private func resume() async {
        guard let api = studio.api, !room.isEmpty else { return }
        let home = desk.area == .office && desk.officePath.isEmpty && context.job == nil ? desk.selectedModel : nil
        let fallback = VoiceTurn.fallbackModel(homeSelection: home, owner: studio.owner, in: studio.state)
        await call.prepare(api:api,context:context,roomID:room,preferredModel:fallback,
                           setup:studio.setupPreferences)
    }
}


/// Capture may reopen between hands-free turns. Keep a live strip suspended
/// through those handoffs, but never launch from a pending text request.
enum DirectorFlight {
    static func raised(wasLive: Bool, recording: Bool, automatic: Bool, reopening: Bool,
                       answering: Bool, playing: Bool, audible: Bool, sinceSpeech: Double) -> Bool {
        recording || audible || (wasLive && (playing || (automatic && (reopening || answering))
                                            || (sinceSpeech >= 0 && sinceSpeech < 0.24)))
    }
}

/// Only the renderer owns the clock. Per-frame updates do not invalidate the
/// office, panel or transcript. The only hit target while live is the strip.
private struct DirectorRibbon: View {
    let call: DirectorCall
    let stage: DirectorStage
    let window: DirectorWindow
    let dock: DirectorDock
    let covered: Bool
    let reduced: Bool
    @Binding var floating: Bool
    let stop: () -> Void
    let landed: () -> Void
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    @Environment(\.scenePhase) private var scene
    @Environment(\.appearsActive) private var front
    @AccessibilityFocusState private var liveFocus: Bool
    @State private var motion = VoiceBandMotion()
    @State private var suspension = RibbonSuspension()
    @State private var activity = Activity.quiet
    @State private var lastPlayback: TimeInterval?
    @State private var captured = false

    private enum Activity: String {
        case quiet = "Waiting"
        case listening = "Listening"
        case input = "Your voice"
        case output = "Director speaking"
        case both = "Both voices"
    }

    private struct Gate: Equatable {
        let foreground, microphone, preparing, automatic, answering, reduced: Bool
        let playback: Int
    }
    private var gate: Gate {
        Gate(foreground: !covered && front && scene == .active,
             microphone: call.mic.recording, preparing: call.mic.preparing,
             automatic: call.handsFree, answering: call.active, reduced: reduced,
             playback: call.playbackChange)
    }

    var body: some View {
        let state = gate
        let dark = ink.dark
        let sample = motion
        let pose = suspension
        let rect = stage.placement(origin: dock.bounds, lift: pose.lift)
        ZStack {
            if pose.travel > 0 {
                Ellipse()
                    .fill(.black.opacity((dark ? 0.45 : 0.18) * pose.lift))
                    .frame(width: rect.height * 1.03, height: rect.height * 0.09)
                    .blur(radius: rect.height * 0.084)
                    .offset(y: rect.height * 0.34)
                    .allowsHitTesting(false)
                Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: true) { context, size in
                    VoiceBandMesh.draw(in: &context, size: size, dark: dark, motion: sample, pose: pose)
                }
                .shadow(color: .black.opacity(dark ? 0.37 : 0.19),
                        radius: 0.5 + 6.8 * pose.lift, y: 0.9 + 11.5 * pose.lift)
                .allowsHitTesting(false)
            }
            if floating {
                Button(action: stop) {
                    Color.clear
                        .frame(width: max(44, rect.width * 0.84), height: max(44, rect.height * 0.82))
                        .contentShape(Ellipse())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Stop Director voice and return")
                .accessibilityValue(activity.rawValue)
                .accessibilityFocused($liveFocus)
                .accessibilityAction(.escape) { stop() }
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .onChange(of: floating) { _, active in liveFocus = active }
        .task(id: state) { await follow(state) }
    }

    private func settle() {
        motion.rest()
        suspension = RibbonSuspension()
        lastPlayback = nil
        activity = .quiet
        if floating { floating = false }
        if dock.away {
            dock.away = false
            desk.directorLifted = false
            if captured, gate.foreground, !window.covered, !call.mic.recording, !call.playbackBusy,
               !call.handsFree, !call.active {
                StudioFeedback.shared.signal(.dock)
            }
            captured = false
            landed()
        }
    }

    private func follow(_ state: Gate) async {
        guard state.foreground else {
            if floating || state.microphone || call.playbackBusy { stop() }
            settle()
            return
        }
        let start = ProcessInfo.processInfo.systemUptime
        var previous = start - 1.0 / 30
        while !Task.isCancelled {
            let playing = call.playbackBusy
            if window.covered && (floating || state.microphone || playing || state.answering) {
                stop()
                settle()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let dt = min(now - previous, 0.075)
            let levels = call.sampleLevels()
            let input = state.microphone ? levels.input : 0
            let cue = levels.speaking ? call.sampleWordCue() : 0
            let audible = levels.speaking || levels.output > 0
            if audible { lastPlayback = now }
            let next: Activity = input > 0 ? (audible ? .both : .input)
                : (audible ? .output : (state.microphone ? .listening : .quiet))
            if next != activity { activity = next }
            let raised = DirectorFlight.raised(
                wasLive: floating, recording: state.microphone, automatic: state.automatic,
                reopening: state.preparing, answering: state.answering, playing: playing,
                audible: audible, sinceSpeech: lastPlayback.map { now - $0 } ?? .infinity
            )
            if state.microphone && !captured { captured = true }
            if raised && !dock.away {
                dock.away = true
                desk.directorLifted = true
            }
            if raised != floating { floating = raised }
            var frame = motion
            if state.reduced { frame.rest() }
            else {
                frame.step(input: input, output: levels.output, wordCue: cue, seconds: dt,
                           systemSpeaking: levels.speaking && cue > 0)
            }
            var pose = suspension
            if state.reduced { pose = raised ? .suspended : RibbonSuspension() }
            else {
                pose.step(raised: raised, input: frame.input, output: frame.output, seconds: dt, reduced: false)
            }
            if !raised && pose.travel == 0 {
                if dock.away { settle(); return }
                frame.rest()
            }
            if frame != motion { motion = frame }
            if pose != suspension { suspension = pose }
            previous = now
            let pending = state.answering || playing || (call.fastDone && now - start < 0.8)
            guard raised || pending || pose.transitioning else { return }
            let rendering = !state.reduced && (raised || pose.transitioning)
            do { try await Task.sleep(for: .milliseconds(rendering ? 34 : 90)) }
            catch { return }
        }
    }
}

/// Lift is a bounded, reversible path. Only actual envelopes drive the
/// resting attitude while suspended. No elapsed-time idle loop is used.
struct RibbonSuspension: Equatable, Sendable {
    private(set) var travel = 0.0
    private(set) var lean = 0.0

    static var suspended: Self {
        var pose = Self()
        pose.travel = 1
        return pose
    }

    var lift: Double { travel * travel * (3 - 2 * travel) }
    var tipping: Double { 4 * lift * (1 - lift) }
    var scale: Double { 0.54 + 0.445 * lift }
    var pitch: Double { 0.245 * tipping }
    var yaw: Double { -0.073 * tipping }
    var roll: Double { 0.0698 * lean * lift }
    var offset: Double {
        let response = lean >= 0 ? 0.025 * lean : 0.015 * lean
        return 0.058 - 0.088 * lift + 0.067 * tipping + response * lift
    }
    var transitioning: Bool { travel > 0 && travel < 1 }

    mutating func step(raised: Bool, input: Double, output: Double, seconds: Double, reduced: Bool) {
        if reduced {
            self = RibbonSuspension()
            return
        }
        guard seconds.isFinite, seconds > 0 else { return }
        let increment = raised ? seconds / 0.365 : -seconds / 0.225
        travel = min(1, max(0, travel + increment))
        let target = raised ? min(1, max(-1, input - output)) : 0
        lean += (target - lean) * (-expm1(-seconds / 0.132))
        if abs(target - lean) < 0.0005 { lean = target }
        if travel == 0 { lean = 0 }
    }
}

/// Direction is signed. Equal measured levels balance, while system TTS
/// word timing controls a separate glint on the rim and never the geometry.
struct VoiceBandMotion: Equatable, Sendable {
    private(set) var input = 0.0
    private(set) var output = 0.0
    private(set) var phase = 0.0
    private(set) var overlap = 0.0
    private(set) var wordCue = 0.0
    private(set) var wordAngle = 0.0
    var energy: Double { min(1, input + output) }
    var hasEnergy: Bool { input > 0 || output > 0 || wordCue > 0 || overlap > 0 }

    mutating func rest() {
        input = 0
        output = 0
        wordCue = 0
        overlap = 0
    }

    mutating func step(input incoming: Double, output outgoing: Double, wordCue cue: Double, seconds dt: Double,
                       systemSpeaking: Bool = false) {
        guard dt.isFinite && dt > 0 else { return }
        func channel(_ current: Double, _ sample: Double, rate: Double = 1) -> Double {
            let desired = sample.isFinite ? min(1, max(0, sample)) : 0
            let tau = desired > current ? 0.048 : 0.155
            let value = desired + (current - desired) * exp(-dt * rate / tau)
            if value < 0.004 { return 0 }
            if abs(desired - value) < 0.0001 { return desired }
            return value
        }
        input = channel(input, incoming)
        output = channel(output, outgoing)
        phase = (phase + (input - output) * 4.4 * dt).truncatingRemainder(dividingBy: 2 * .pi)
        wordCue = cue.isFinite ? min(1, max(0, cue)) : 0
        // Use simultaneous raw measurements, never the independent release
        // tails. A system word onset (< 60 ms) is a timing cue, not PCM.
        let simultaneous: Double
        if incoming.isFinite, outgoing.isFinite, incoming > 0.39, outgoing > 0.22 {
            simultaneous = (min(incoming, outgoing) - 0.22) * 2.8
        } else if incoming.isFinite, incoming > 0.39, systemSpeaking, wordCue > 0.62 {
            simultaneous = min(0.55, incoming - 0.22) * wordCue
        } else { simultaneous = 0 }
        overlap = channel(overlap, simultaneous, rate: 1.3)
        if wordCue > 0 {
            wordAngle = (wordAngle - wordCue * 2.9 * dt).truncatingRemainder(dividingBy: 2 * .pi)
        }
    }
}

/// The cross section is a shallow closed pill. After one turn both local
/// coordinates reverse, so the second face joins the first without a seam.
enum VoiceBandMesh {
    static let tau = Double.pi * 2
    static let roundover = 0.073
    private typealias V = SIMD3<Double>
    private static let ivory = V(211, 221, 222)
    private static let colors: [V] = [
        V(24,34,40), V(36,74,92), V(170,189,199), V(233,236,233),
        V(108,149,160), V(51,85,110), V(24,34,40)
    ]

    struct Pitch: Equatable {
        let scale: Double
        let segments: Int

        init(width: Double, height: Double) {
            scale = min(width * 0.268, height * 0.414)
            segments = width < 325 ? 134 : 182
        }
    }

    static func halfWidth(u: Double, energy: Double, phase: Double) -> Double {
        let breathing = energy * (0.055 + 0.035 * cos(3 * u - phase))
        return 0.32 + breathing + 0.006 * sin(5 * u + 0.6) + 0.003 * sin(9 * u - 1.1)
    }

    private struct Section {
        let center, across, normal: V
        let width: Double

        init(_ u: Double, _ energy: Double, _ phase: Double, _ pitch: Double, _ yaw: Double) {
            let wave = sin(2 * u - phase)
            let twist = u * 0.5 - 0.48 + 0.31 * energy * wave
            let cs = cos(twist), sn = sin(twist)
            let x = 1.18 * cos(u), y = sin(u)
            let cp = cos(pitch), sp = sin(pitch)
            let cy = cos(yaw), sy = sin(yaw)
            func camera(_ r: Double, _ h: Double) -> V {
                let up = 0.48 * y * r + 0.87727 * h
                let depth = 0.87727 * y * r - 0.48 * h
                let rise = up * sp + depth * cp
                return V(x * r * cy + rise * sy, up * cp - depth * sp, rise * cy - x * r * sy)
            }
            center = camera(1, 0.2 * sin(2*u - 0.6) + 0.15 * energy * wave)
            across = camera(cs, sn)
            normal = camera(-sn, cs)
            width = VoiceBandMesh.halfWidth(u: u, energy: energy, phase: phase)
        }

        func position(_ span: Double, _ zLocal: Double) -> V {
            center + across * span + normal * zLocal
        }
    }

    private static func project(_ p: V) -> V {
        let factor = 1 / (1 - 0.093 * p.z)
        return V((p.x + 0.13 * p.y) * factor, (p.y - 0.13 * p.x) * factor, p.z)
    }

    static func edge(u: Double, v: Double, energy: Double, phase: Double, zLocal: Double = 0,
                     pitch: Double = 0, yaw: Double = 0) -> SIMD3<Double> {
        let section = Section(u, energy, phase, pitch, yaw)
        return project(section.position(v * section.width, zLocal))
    }

    /// The face and cap samples are continuous at the rolled return. The
    /// reverse half uses exactly opposite span, thickness and normal signs.
    static let halfCount = 18
    static func profile(_ sample: Int, width: Double) -> SIMD4<Double> {
        let n = sample % halfCount
        let side = sample % (2 * halfCount) < halfCount ? 1.0 : -1.0
        if n < 10 {
            let v = (Double(n) / 5 - 1) * side
            let dome = 1 - v*v
            let zLocal = side * (roundover + 0.022 * dome * dome)
            return SIMD4(v * (width - roundover), zLocal, 0.356 * v * dome, side)
        }
        let angle = Double.pi * (0.5 - Double(n - 10) / 8)
        let face = cos(angle) * side
        let axial = sin(angle) * side
        return SIMD4(side * (width - roundover) + roundover * face, roundover * axial, face, axial)
    }

    // The parked perimeter is the same closed section compressed into a
    // fine tubular loop. Its half-twist is invisible until it opens in flight.
    static func rolled(span: Double, thickness: Double, cosTwist: Double, sinTwist: Double,
                       cosU: Double, sinU: Double) -> SIMD3<Double> {
        let x = 0.218 * span, z = 0.57 * thickness
        let r = 1 + x * cosTwist - z * sinTwist
        return SIMD3(cosU * r, sinU * r, x * sinTwist + z * cosTwist)
    }

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    private struct Silk {
        let pigment, thread: V
        let sweep, cue, meridian, phase, energy: Double

        init(_ u: Double, _ motion: VoiceBandMotion, lift: Double) {
            let wave = motion.phase
            let sweep = pow(0.5 + 0.5 * cos(u-wave), 3.0)
            let sample = 3 + 2.98 * sin(u - wave + 0.36 * (motion.input-motion.output))
            let i = Int(sample)
            let mix = sample - Double(i)
            let tint = colors[i] + (colors[i+1] - colors[i]) * mix
            let saturation = clamp(0.70 + 0.08 * sweep + 0.105 * lift + 0.155 * motion.energy)
            self.sweep = sweep
            self.energy = motion.energy
            self.phase = 3*u - 0.7 - wave
            meridian = cos(0.5*u)
            thread = ivory + (tint - ivory) * 0.78
            let silk = ivory + (tint - ivory) * saturation
            let gold = 0.6 * motion.overlap * pow(0.5 + 0.5 * sin(u + 0.12), 5.0)
            pigment = silk + (V(255,185,59) - silk) * gold
            cue = motion.wordCue * pow(0.5 + 0.5 * cos(u-motion.wordAngle), 26.0)
        }

        func lit(incidence: Double, depth: Double, v: Double, dark: Bool) -> V {
            let near = clamp(0.5 + 0.39 * depth)
            let nap = v * meridian
            let sheen = pow(0.5 + 0.5 * cos(phase + 0.65 * nap), 6.0)
            let fold = 0.94 + 0.055 * nap - 0.072 * v * v
            let intensity = fold * (0.39 + 0.41 * near + 0.19 * incidence + 0.145 * sheen + 0.19 * energy * sweep)
            let glint = near * (sheen*30 + 13*sweep) + 32 * pow(max(0, incidence), 4.0)
            let warmth = 2 + 3 * energy
            let ink = dark ? V(12,16,23) : V(10,15,21)
            let gloss = V(glint + warmth * near, glint, glint * 0.98)
            let highlight = V(53,41,20) * (pow(abs(v), 6.0) * cue)
            return ink + pigment * intensity + gloss + highlight
        }
    }

    private struct Vertex {
        let p, color: V
    }

    private static func surface(_ pitch: Pitch, _ motion: VoiceBandMotion, _ pose: RibbonSuspension,
                                _ dark: Bool, _ factor: Double, _ center: SIMD2<Double>,
                                _ rimRadius: Double) -> [Vertex] {
        let unfold = pose.lift
        let du = tau / Double(pitch.segments)
        let cs = cos(pose.roll), sn = sin(pose.roll)
        let upright = 0.78 + 0.22 * pose.lift
        var vertices: [Vertex] = []
        vertices.reserveCapacity(pitch.segments * 2 * halfCount)
        for i in 0..<pitch.segments {
            let u = Double(i) * du
            let current = Section(u, motion.energy, motion.phase, pose.pitch, pose.yaw)
            let finish = Silk(u, motion, lift: pose.lift)
            let wave = sin(2*u - motion.phase)
            let twist = 0.5*u - 0.48 + 0.31 * motion.energy * wave
            let cosTwist = cos(twist), sinTwist = sin(twist)
            let cosU = cos(u), sinU = sin(u)
            for j in 0..<(2 * halfCount) {
                let s = profile(j, width: current.width)
                let position = current.position(s.x,s.y)
                let v = min(1, max(-1, s.x / (current.width - roundover)))
                let radial = s.z * cosTwist - s.w * sinTwist
                let axial = s.z * sinTwist + s.w * cosTwist
                let normalY = radial * sinU * 0.48 + axial * 0.87727
                let normalZ = radial * sinU * 0.87727 - axial * 0.48
                let incidence = -0.32 * cosU * radial - 0.71 * normalY + 0.62 * normalZ
                let rgb = finish.lit(incidence: incidence, depth: position.z, v: v, dark: dark)
                let p = project(position)
                let x = (p.x * cs - p.y * sn) * factor + center.x
                let y = (p.x * sn + p.y * cs) * factor * upright + center.y
                let full = V(x, y, p.z)
                if unfold < 1 {
                    let loop = rolled(span: s.x, thickness: s.y, cosTwist: cosTwist,
                                      sinTwist: sinTwist, cosU: cosU, sinU: sinU)
                    let ring = V(center.x + loop.x * rimRadius, center.y + loop.y * rimRadius, loop.z)
                    let gloss = max(0, axial * 0.92 - radial * (cosU + sinU) * 0.26)
                    let thread = finish.thread * (0.68 + 0.34 * gloss) + V(repeating: 38 * pow(gloss, 5))
                    vertices.append(Vertex(p: ring + (full - ring) * unfold,
                                           color: thread + (rgb - thread) * unfold))
                } else {
                    vertices.append(Vertex(p: full, color: rgb))
                }
            }
        }
        return vertices
    }

    /// Continuous Gouraud interpolation into a small supersampled buffer.
    /// Subpixel coverage plus a depth test closes gaps at the self-overlap.
    private static func triangle(_ a: Vertex, _ b: Vertex, _ c: Vertex, _ width: Int, _ height: Int,
                                 _ depth: UnsafeMutableBufferPointer<Float>,
                                 _ pixels: UnsafeMutableBufferPointer<UInt32>) {
        let v = b.p - a.p, w = c.p - a.p
        let determinant = v.x*w.y - v.y*w.x
        guard abs(determinant) > 1e-10 else { return }
        let left = max(0, Int(floor(min(a.p.x,b.p.x,c.p.x))))
        let right = min(width-1, Int(ceil(max(a.p.x,b.p.x,c.p.x))))
        let top = max(0, Int(floor(min(a.p.y,b.p.y,c.p.y))))
        let bottom = min(height-1, Int(ceil(max(a.p.y,b.p.y,c.p.y))))
        guard left <= right, top <= bottom else { return }
        let reciprocal = 1 / determinant
        let dv = b.color - a.color, dw = c.color - a.color
        func byte(_ value: Double) -> UInt32 { UInt32(max(0, min(255, value + 0.5))) }
        for y in top...bottom {
            let py = Double(y) + 0.5 - a.p.y
            for x in left...right {
                let px = Double(x) + 0.5 - a.p.x
                let beta = (px*w.y - py*w.x) * reciprocal
                let gamma = (v.x*py - v.y*px) * reciprocal
                guard beta >= -0.00001, gamma >= -0.00001, beta+gamma <= 1.00001 else { continue }
                let i = y*width + x
                let z = Float(a.p.z + beta*v.z + gamma*w.z)
                guard z > depth[i] else { continue }
                depth[i] = z
                let hash = (UInt32(truncatingIfNeeded: i ^ (i >> 5)) &* 0x68e31da4) >> 24
                let grain = Double(Int(hash) - 128) * 0.025
                let color = a.color + dv * beta + dw * gamma + V(repeating: grain)
                pixels[i] = byte(color.x) | (byte(color.y) << 8) | (byte(color.z) << 16) | 0xFF00_0000
            }
        }
    }

    // Resolve coverage in premultiplied color. Only silhouette samples and
    // the seam where two depths overlap need a filter. Leave the weave sharp.
    private static func resolveContours(_ width: Int, _ height: Int,
                                        _ depth: UnsafeMutableBufferPointer<Float>,
                                        _ pixels: UnsafeMutableBufferPointer<UInt32>) {
        guard width > 2, height > 2 else { return }
        let source = Array(pixels)
        for y in 1..<(height - 1) {
            let row = y * width
            for i in (row + 1)..<(row + width - 1) {
                let z = depth[i]
                if !z.isFinite {
                    if !depth[i-1].isFinite && !depth[i+1].isFinite &&
                       !depth[i-width].isFinite && !depth[i+width].isFinite { continue }
                } else if abs(z - depth[i-1]) < 0.28 && abs(z - depth[i+1]) < 0.28 &&
                          abs(z - depth[i-width]) < 0.28 && abs(z - depth[i+width]) < 0.28 {
                    continue
                }
                var rb: UInt32 = 0, ga: UInt32 = 0
                for dy in -1...1 {
                    let offset = i + dy * width
                    for dx in -1...1 {
                        let weight: UInt32 = (dx == 0 ? 2 : 1) * (dy == 0 ? 2 : 1)
                        let value = source[offset+dx]
                        rb += (value & 0x00FF00FF) * weight
                        ga += ((value >> 8) & 0x00FF00FF) * weight
                    }
                }
                pixels[i] = ((rb >> 4) & 0x00FF00FF) | ((ga << 4) & 0xFF00FF00)
            }
        }
    }

    static func draw(in context: inout GraphicsContext, size: CGSize, dark: Bool, motion: VoiceBandMotion,
                     pose: RibbonSuspension) {
        let pitch = Pitch(width: size.width, height: size.height)
        guard pitch.scale > 0 else { return }
        let density = 2.6
        let width = Int(ceil(min(size.width, size.height * 1.90) * density))
        let height = Int(ceil(size.height * density))
        guard width > 0, height > 0, width <= 1600, height <= 1400 else { return }
        let origin = SIMD2(Double(width) * (0.5 - 0.01 * pose.lift),
                           Double(height) * (0.5 + (0.01 + pose.offset) * pose.lift))
        let radius = Double(min(width, height)) * 0.449
        let mesh = surface(pitch, motion, pose, dark, pitch.scale * pose.scale * density, origin, radius)
        let samples = halfCount * 2
        var data = Data(count: width * height * 4)
        var depths = [Float](repeating: -.infinity, count: width * height)
        data.withUnsafeMutableBytes { (storage: UnsafeMutableRawBufferPointer) in
            let pixels = storage.bindMemory(to: UInt32.self)
            depths.withUnsafeMutableBufferPointer { z in
                for i in 0..<pitch.segments {
                    let row = i * samples
                    let wraps = i + 1 == pitch.segments
                    let next = wraps ? 0 : row + samples
                    for j in 0..<samples {
                        let other = wraps ? (j + halfCount) % samples : j
                        let a = mesh[row + j], b = mesh[next + other]
                        let c = mesh[next + (other + 1) % samples], d = mesh[row + (j + 1) % samples]
                        triangle(a,d,b,width,height,z,pixels)
                        triangle(d,c,b,width,height,z,pixels)
                    }
                }
                resolveContours(width, height, z, pixels)
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: width*4, space: rgb,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return }
        let visibleWidth = Double(width) / density
        let bounds = CGRect(x: (size.width - visibleWidth) * 0.5, y: 0, width: visibleWidth, height: size.height)
        context.draw(Image(decorative: image, scale: 1).interpolation(.high), in: bounds)
    }
}
