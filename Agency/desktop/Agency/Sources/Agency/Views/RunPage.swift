import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MissingItem: View {
    var noun = "Item"
    var body: some View {
        ContentUnavailableView("\(noun) unavailable",systemImage:"lock",
            description:Text("Check that this device still has access to the room."))
    }
}

struct RunPage: View {
    @Environment(Studio.self) private var studio
    let id: String
    @Environment(Desk.self) private var desk
    @State private var snapshot: Preset?
    var body: some View {
        if let job = studio.state.job(id) {
            RunDetail(job: job, events: studio.state.events(in: id),
                      team: snapshot ?? studio.state.preset(job.preset), cursor: desk.cursor(for: id))
                .task(id:id) {
                    guard let api = studio.api else { return }
                    snapshot = try? await api.fetch("jobs/"+id+"/team")
                }
        } else { MissingItem(noun:"Run") }
    }
}

enum RunEdit: String, Identifiable {
    case revise = "Revise brief", challenge = "Challenge the goal", branch = "Branch from here"
    case swap = "Switch model", reuse = "Save this team"
    var id: Self { self }
    var action: String {
        switch self {
        case .revise: "revise"
        case .challenge: "challenge"
        case .branch: "branch"
        case .swap: "switch"
        case .reuse: "saveTeam"
        }
    }
}

extension Job {
    func showsAnswerFirst(team: Preset?) -> Bool {
        guard status == "done", result.nonempty != nil else { return false }
        if let team, !team.people.isEmpty { return team.people.count == 1 }
        return preset == "director" || preset == "solo"
    }
}

struct RunDetail: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    @State private var expandedBrief = false
    @State private var showTrace = false
    @State private var copied = false
    private var answerFirst: Bool { job.showsAnswerFirst(team:team) }
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceTransparency) private var opaque
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.supportsMultipleWindows) private var supportsWindows
    @Environment(\.openWindow) private var openWindow
    private var compact: Bool { widthClass == .compact }
    #else
    private var compact: Bool { false }
    #endif
    @State private var editing: RunEdit?
    @State private var continuation: WakeSchedule?
    @State private var approvedSource: String?
    private var sourceIdentity: String {
        "\(studio.zone)-\(job.id)-\(job.status)-\(job.revision)-\(studio.owner)-\(events.last?.id ?? "")"
    }
    private var canContinue: Bool {
        let author = job.owner == "owner" || studio.state.devices.contains { $0.id == job.owner && $0.owner && !$0.revoked }
        return author && approvedSource == sourceIdentity && studio.owner && job.status == "done"
            && job.transferTo?.nonempty == nil && job.transferID?.nonempty == nil
    }
    private var continuationLabel: String {
        studio.state.schedules.contains { $0.sourceJob == job.id } ? "Edit this schedule" : "Keep doing this"
    }
    @State private var confirmCancel = false
    @State private var eventFilter = ""
    @State private var showAll = false
    let job: Job
    let events: [RunEvent]
    let team: Preset?
    @Bindable var cursor: RunCursor
    private var selectedIndex: Int { cursor.index(in: events) }
    private var current: RunEvent? { events.indices.contains(selectedIndex) ? events[selectedIndex] : nil }
    private var choices: [Job] { studio.state.latest.filter { $0.id != job.id } }
    private var frame: Binding<Int> {
        Binding(get: { selectedIndex }, set: { scrub($0) })
    }
    private func scrub(_ index: Int) {
        let before = cursor.feedback
        cursor.scrub(to: index, in: events)
        if cursor.feedback != before { StudioFeedback.shared.signal(.step) }
    }
    private var filtered: [RunEvent] {
        let items = events.reversed().filter { e in
            eventFilter.trimmed.isEmpty || e.text.localizedStandardContains(eventFilter)
                || e.shortRoute.localizedStandardContains(eventFilter) || e.kind.localizedStandardContains(eventFilter)
                || studio.state.route(e, team: team).localizedStandardContains(eventFilter)
        }
        return showAll ? items : Array(items.prefix(8))
    }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { bounds in
            let layout = InstrumentLayout(size: bounds.size, compact: compact, largeText: typeSize >= .xxLarge,
                                          accessibleText: typeSize.isAccessibilitySize)
            Group {
                if let division = bounds.workspaceDivision, let team {
                    dividedRun(Trace(team, events), division: division)
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:20) {
                            masthead(layout.arrangement == .linked)
                            if answerFirst {
                                answer
                                traceDisclosure(layout:layout)
                                summary
                            } else {
                                if let team { instruments(Trace(team,events),layout:layout) }
                                Divider()
                                summary
                                receipts
                            }
                        }
                        .frame(maxWidth:1290,alignment:.leading)
                        .padding(.horizontal,layout.margin)
                        .padding(.top,layout.short ? 12 : 23).padding(.bottom,48)
                        .frame(maxWidth:.infinity)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await studio.refresh(force: true) }
            .background {
                LinearGradient(colors: opaque ? [ink.paper, ink.paper] : ink.runSurface,
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
            }
        }
        .navigationTitle(team?.name ?? "Assignment").inlineTitle()
        .onChange(of:showTrace) { if !showTrace && answerFirst { cursor.playing = false } }
        .task(id:copied) {
            guard copied else { return }
            try? await Task.sleep(for:.seconds(2))
            if !Task.isCancelled { copied = false }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Use this team", systemImage: "person.2.badge.plus") { editing = .reuse }
                    .disabled(!studio.owner)
            }.visibilityPriority(.high)
        }
        .task(id:sourceIdentity) {
            guard studio.owner, job.status == "done", job.guestOnly != true,
                  job.source?.hasPrefix("schedule/") != true, let api = studio.api else { return }
            let source = sourceIdentity
            let allowed = (try? await api.canContinue(job)) == true
            guard !Task.isCancelled, source == sourceIdentity else { return }
            approvedSource = allowed ? source : nil
        }
        .sheet(item:$continuation) { schedule in ScheduleEditor(initial:schedule).editorSheet() }
        .sheet(item: $editing) { edit in
            RunEditor(job: job, edit: edit, cause: current).editorSheet()
        }
        .confirmationDialog("Cancel this assignment?", isPresented: $confirmCancel) {
            Button("Cancel assignment", role: .destructive) { send("cancel") }
            Button("Keep working", role: .cancel) {}
        } message: { Text("The history and any completed files will remain.") }
        .task(id: cursor.playing && phase == .active) {
            guard cursor.playing, phase == .active else { return }
            while !Task.isCancelled && cursor.playing {
                do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                guard !Task.isCancelled, cursor.playing else { return }
                cursor.advance(in: events)
            }
        }
    }

    private func masthead(_ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
            line {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 10) {
                        StatusWord(word: job.status)
                        Text("Revision \(job.revision)").font(.caption.monospacedDigit()).foregroundStyle(ink.muted)
                        if let jobHost = team?.name.nonempty, wide && !compact && typeSize < .xxLarge {
                            Text("· \(jobHost)").font(.caption).foregroundStyle(ink.muted).lineLimit(1)
                        }
                    }
                    Text(job.label).font(.title2.weight(.semibold)).foregroundStyle(ink.ink).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                if wide { jobActions }
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(current?.progress ?? job.progress)%")
                        .font(.title.weight(.medium)).monospacedDigit()
                        .foregroundStyle(current?.reversal == true ? ink.warning : ink.ink)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: current?.progress)
                    if cursor.eventID != nil { Text("At event").font(.caption).foregroundStyle(ink.gold) }
                }
            }
            if !wide { jobActions }
        }
    }

    private var jobActions: some View {
        GlassEffectContainer(spacing: 9) {
            HStack(spacing: 10) {
                if ["running", "queued"].contains(job.status) {
                    Button("Pause", systemImage: "pause") { send("pause") }
                } else if job.status == "paused" {
                    Button("Resume", systemImage: "play") { send("resume") }
                } else if ["failed", "cancelled"].contains(job.status) {
                    Button("Retry", systemImage: "arrow.clockwise") { send("retry") }
                }
                DirectorPhoneKey(context: TalkContext(room: job.room, job: job.id), diameter: 44)
                options
            }
            .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
            .disabled(!studio.canSubmit)
        }
    }

    private var answer: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(verbatim:job.result).font(.body).lineSpacing(4).foregroundStyle(ink.ink)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled).privacySensitive()
                .accessibilityIdentifier("assignment-answer")
            let arrangement = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment:.leading,spacing:10)) : AnyLayout(HStackLayout(spacing:12))
            arrangement {
                Button(copied ? "Copied" : "Copy",systemImage:copied ? "checkmark" : "doc.on.doc") {
                    #if os(macOS)
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(job.result,forType:.string)
                    #else
                    UIPasteboard.general.setItems([[UTType.plainText.identifier:job.result]],options:[.localOnly:true])
                    copied = true
                    #endif
                }
                ShareLink(item:job.result) { Label("Share",systemImage:"square.and.arrow.up") }
            }.buttonStyle(.bordered).controlSize(.large)
            if canContinue { continueButton }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var continueButton: some View {
        Button(continuationLabel,systemImage:"repeat") {
            continuation = .continuing(job,in:studio.state)
        }.buttonStyle(.glass).controlSize(.large).disabled(!studio.canSubmit)
    }

    private func traceDisclosure(layout: InstrumentLayout?) -> some View {
        DisclosureGroup("How it happened",isExpanded:$showTrace) {
            if showTrace {
                VStack(alignment:.leading,spacing:16) {
                    if let team {
                        let trace = Trace(team,events)
                        if let layout { instruments(trace,layout:layout) }
                        else {
                            TeamMap(trace:trace,event:current,roleID:$cursor.roleID,condensed:true)
                            playhead
                            WovenTimeline(trace:trace,cursor:frame,condensed:true)
                        }
                    }
                    receipts
                }.padding(.top,12)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(studio.state.decisions(in: job.id).filter { $0.status == "pending" }) { item in
                DecisionCard(item: item, showJob: false)
            }
            DisclosureGroup("Brief and ownership", isExpanded: $expandedBrief) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(job.brief).textSelection(.enabled)
                    Text("Owner · \(studio.state.participant(job.owner))").font(.subheadline)
                    Text([team?.name ?? job.preset, studio.state.profile(job.model)?.name ?? job.model, studio.state.host].joined(separator: " · "))
                        .foregroundStyle(ink.muted).font(.subheadline)
                    Text("Tokens · \(job.spent)" + (job.budget > 0 ? " of \(job.budget)" : "")).font(.subheadline)
                    if job.estimate > 0 { Text("Estimate · \(job.estimate, format: .currency(code: "USD"))") }
                    if job.goals.count > 1 {
                        ForEach(Array(job.goals.dropLast().enumerated()), id: \.offset) { i, goal in
                            Text("Earlier brief \(i+1)").commandLabel()
                            Text(goal).foregroundStyle(ink.muted)
                        }
                    }
                    NavigationLink("Open room", value: Destination.room(job.room))
                    if let parent = job.parent {
                        NavigationLink("Compare with original", value: Destination.compare(parent, job.id))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 9)
            }
            if !answerFirst {
                if !job.result.isEmpty {
                    Text("Result").font(.headline).foregroundStyle(ink.verified)
                    answer
                } else if canContinue { continueButton }
            }
            if !job.artifacts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Files").font(.headline)
                    ForEach(job.artifacts) { file in
                        NavigationLink(value: Destination.file(file.id)) {
                            Label(file.name, systemImage: "doc.text").lineLimit(2).frame(minHeight: 40)
                        }
                    }
                }
            }
        }
    }

    private var receipts: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ledger").font(.title3.weight(.semibold))
            TextField("Find a person, event or phrase", text: $eventFilter).textFieldStyle(.roundedBorder)
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(filtered) { event in
                    EventRow(event: event, selected: event.id == current?.id) {
                        if let index = events.firstIndex(where: { $0.id == event.id }) {
                            scrub(index)
                        }
                    }
                }
            }
            if !showAll && events.count > 8 { Button("Show all events") { showAll = true } }
        }
    }
    private func send(_ action: String) {
        Task { await studio.submit(.init(action:action,job:job.id,version:job.revision)) }
    }
    private var options: some View {
        Menu {
            #if os(iOS)
            if supportsWindows {
                Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                    openWindow(id: "assignment", value: AssignmentWindow(job: job.id))
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            #endif
            if !job.finished {
                Button("Revise brief",systemImage:"pencil") { editing = .revise }
                if ["queued","running","paused"].contains(job.status) {
                    Button("Challenge goal",systemImage:"exclamationmark.bubble") { editing = .challenge }
                }
                Button("Switch model",systemImage:"arrow.triangle.swap") { editing = .swap }
            }
            if canContinue {
                Button(continuationLabel,systemImage:"repeat") { continuation = .continuing(job,in:studio.state) }
            }
            Button("Branch",systemImage:"arrow.triangle.branch") { editing = .branch }
            Button("Save team",systemImage:"person.2") { editing = .reuse }.disabled(!studio.owner)
            if !choices.isEmpty {
                Menu("Compare with") {
                    ForEach(choices) { other in
                        NavigationLink(other.label,value:Destination.compare(job.id,other.id))
                    }
                }
            }
            if !job.finished {
                Divider()
                Button("Cancel assignment",role:.destructive) { confirmCancel = true }
            }
        } label: { Label("Actions",systemImage:"ellipsis.circle") }
    }

    private func dividedRun(_ trace: Trace, division: WorkspaceDivision) -> some View {
        // Each pane can scroll independently. Only the second owns transport.
        // The scene's cursor stays the single source of truth across a fold.
        let arrangement = division.sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: division.gap))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: division.gap))
        return arrangement {
            ScrollView {
                VStack(alignment:.leading, spacing:14) {
                    masthead(false)
                    if answerFirst { answer }
                    else { TeamMap(trace:trace,event:current,roleID:$cursor.roleID,condensed:true) }
                }.padding(14)
            }
            .frame(width: division.first.width, height: division.first.height)
            ScrollView {
                VStack(alignment:.leading, spacing:16) {
                    if answerFirst {
                        traceDisclosure(layout:nil)
                        summary
                    } else {
                        playhead
                        WovenTimeline(trace:trace,cursor:frame,condensed:true)
                        Divider()
                        summary
                        receipts
                    }
                }.padding(14)
            }
            .frame(width: division.second.width, height: division.second.height)
        }
    }

    @ViewBuilder
    private func instruments(_ trace: Trace, layout: InstrumentLayout) -> some View {
        // The cursor is scene-owned. Changing this arrangement never creates
        // a second copy of the assignment, restarts replay or loses a role.
        switch layout.arrangement {
        case .linked:
            HStack(alignment: .top, spacing: layout.gap) {
                TeamMap(trace: trace, event: current, roleID: $cursor.roleID, condensed: layout.short)
                    .frame(width: layout.mapWidth)
                VStack(alignment: .leading, spacing: 15) {
                    WovenTimeline(trace: trace, cursor: frame, condensed: layout.short)
                    playhead
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        case .stacked:
            TeamMap(trace: trace, event: current, roleID: $cursor.roleID, condensed: true)
            playhead
            WovenTimeline(trace: trace, cursor: frame, condensed: true)
        case .focused:
            Picker("View", selection: $cursor.graphMode.withCue(.mode)) {
                Text("Team").tag(0)
                Text("Time").tag(1)
            }
            .pickerStyle(.segmented).labelsHidden()
            if cursor.graphMode == 0 {
                TeamMap(trace: trace, event: current, roleID: $cursor.roleID, condensed: layout.short)
            } else {
                WovenTimeline(trace: trace, cursor: frame, condensed: layout.short)
            }
            playhead
        }
    }

    @ViewBuilder private var playhead: some View {
        if let current {
            VStack(alignment: .leading, spacing: 13) {
                let transport = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(spacing: 12))
                transport {
                    Button { cursor.toggle(in: events) } label: {
                        Label(cursor.playing ? "Pause replay" : "Replay", systemImage: cursor.playing ? "pause.fill" : "play.fill")
                            .labelStyle(.iconOnly).symbolControl()
                    }.buttonStyle(.glass).buttonBorderShape(.circle).disabled(events.count < 2)
                    if events.count > 1 {
                        Slider(value: Binding(get: { Double(selectedIndex) }, set: { frame.wrappedValue = Int($0) }),
                               in: 0...Double(events.count - 1), step: 1) {
                            Text("Event")
                        }
                        .labelsHidden().accessibilityValue("\(selectedIndex+1) of \(events.count), \(current.kind), \(current.progress) percent")
                    }
                    Button("Latest") { cursor.live() }
                        .buttonStyle(.glass).controlSize(.large).disabled(cursor.eventID == nil)
                }
                transport {
                    StatusWord(word: current.kind)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Text("\(selectedIndex+1) / \(events.count) · \(current.at.shortTime)").font(.caption.monospacedDigit())
                        .foregroundStyle(ink.muted)
                }
                NavigationLink(value: Destination.event(current.id)) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(studio.state.route(current, team: team)).font(.subheadline.weight(.medium)).foregroundStyle(ink.relay)
                            Text(current.text).lineLimit(typeSize.isAccessibilitySize ? nil : 4).textSelection(.disabled).foregroundStyle(ink.ink)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(ink.relay)
                    }
                    .multilineTextAlignment(.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if let file = current.artifact {
                    NavigationLink("Open recorded file", value: Destination.file(file))
                }
            }
        } else { Text("Awaiting the first event.").foregroundStyle(ink.muted) }
    }
}

struct RunEditor: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    let job: Job
    let edit: RunEdit
    let cause: RunEvent?
    @State private var prompt = ""
    @State private var evidence = ""
    @State private var name = ""
    @State private var model = ""
    @State private var preset = ""
    @State private var originalRevision = 0
    @State private var permission = false

    var body: some View {
        NavigationStack {
            Form {
                if edit == .reuse {
                    Section {
                        TextField("Team name",text:$name)
                    } footer: {
                        Text("Creates a fresh preset with the working roles and routes. Brief, credentials, model overrides and prior permissions stay behind.")
                    }
                } else {
                    if edit != .swap {
                        Section(edit == .challenge ? "Proposed goal" : "Complete brief") {
                            TextField("What should the team accomplish?",text:$prompt,axis:.vertical).lineLimit(4...12)
                        }
                    }
                    if edit == .challenge {
                        Section("Contrary evidence") {
                            TextField("What changed?",text:$evidence,axis:.vertical).lineLimit(3...8)
                            Text("The job will pause pending a human decision.").font(.footnote)
                        }
                    }
                    if edit == .branch {
                        if let cause {
                            Section("Branch after event \(cause.seq)") { Text(cause.text).lineLimit(5) }
                        }
                        Picker("Team",selection:$preset) {
                            ForEach(studio.state.presets) { Text($0.name).tag($0.id) }
                        }
                    }
                    if [.branch,.swap].contains(edit) {
                        Picker("Model",selection:$model) {
                            ForEach(studio.state.available) { Text($0.name).tag($0.id) }
                        }
                        if studio.state.profile(model)?.local == false {
                            Toggle("Allow this brief and applicable context to use this hosted profile. Usage charges may apply.",isOn:$permission)
                        }
                    }
                }
                if originalRevision > 0 && originalRevision != job.revision {
                    Text("The assignment changed on another device. Close this sheet and review the current revision.").foregroundStyle(.red)
                }
            }.formStyle(.grouped)
            .navigationTitle(edit.rawValue).inlineTitle()
            .toolbar {
                SheetTitle()
                ToolbarItem(placement:.confirmationAction) {
                    Button(edit == .reuse ? "Save and use" : "Confirm") { Task { await apply() } }.disabled(!valid)
                }
            }
        }
        .onAppear {
            guard originalRevision == 0 else { return }
            originalRevision = job.revision; prompt = job.brief; preset = job.preset; model = job.model
            name = (studio.state.preset(job.preset)?.name ?? "Team") + " copy"
        }
    }

    private var valid: Bool {
        guard studio.canSubmit, originalRevision == job.revision else { return false }
        if [.branch,.swap].contains(edit), studio.state.profile(model)?.local == false && !permission { return false }
        switch edit {
        case .swap: return !model.isEmpty && model != job.model
        case .reuse: return !name.trimmed.isEmpty
        case .branch: return !prompt.trimmed.isEmpty
        case .challenge: return !prompt.trimmed.isEmpty && prompt.trimmed != job.brief && !evidence.trimmed.isEmpty
        case .revise: return !prompt.trimmed.isEmpty && prompt.trimmed != job.brief
        }
    }
    private func apply() async {
        var action = OfficeAction(action:edit.action,job:job.id,version:originalRevision)
        switch edit {
        case .branch:
            action.brief = prompt; action.model = model; action.preset = preset; action.cause = cause?.id
        case .swap: action.model = model
        case .challenge: action.brief = prompt; action.text = evidence
        case .revise: action.brief = prompt
        case .reuse: action.name = name
        }
        guard let reply = await studio.submit(action) else { return }
        dismiss()
        if edit == .branch { desk.select(job:reply.id) }
        if edit == .reuse { desk.intent = ""; desk.compose(team:reply.id) }
    }
}

struct EventRow: View {
    @Environment(Studio.self) private var studio
    @Environment(\.studioInk) private var ink
    let event: RunEvent
    var selected = false
    var select: (() -> Void)?
    var body: some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            if let select {
                Button(action:select) {
                    Label("Show event \(event.seq) on timeline",systemImage:selected ? "scope" : "circle")
                        .labelStyle(.iconOnly).symbolControl()
                }.buttonStyle(.plain).foregroundStyle(ink.relay)
            }
            NavigationLink(value:Destination.event(event.id)) {
                VStack(alignment:.leading,spacing:4) {
                    HStack {
                        StatusWord(word:event.kind)
                        Spacer()
                        Text(event.at.shortTime).font(.caption.monospacedDigit()).foregroundStyle(ink.muted)
                    }
                    Text(studio.state.route(event)).font(.caption.weight(.medium)).foregroundStyle(ink.muted)
                    Text(event.text).lineLimit(3)
                }.padding(.vertical,8).multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.accessibilityElement(children:.contain)
    }
}

struct EventPage: View {
    @Environment(Studio.self) private var studio
    let id: String
    var body: some View {
        if let event = studio.state.events.first(where: { $0.id == id }) {
            NativePage {
                StatusWord(word:event.kind)
                Text(event.text).font(.title3).textSelection(.enabled)
                Text(event.at).font(.caption.monospaced()).foregroundStyle(.secondary)
                ForEach(Array(Set([event.actor,event.target])).sorted().filter { !$0.isEmpty },id:\.self) { person in
                    if let agent = studio.state.agent(person) {
                        NavigationLink("\(agent.role) · \(agent.name)",value:Destination.member(agent.id))
                    } else { Text(studio.state.participant(person)) }
                }
                if let cause = event.cause, let causeEvent = studio.state.events.first(where:{ $0.id == cause }) {
                    NavigationLink("Follow evidence · \(causeEvent.text.subject)",value:Destination.event(cause))
                }
                if let artifact = event.artifact {
                    NavigationLink("Open file",value:Destination.file(artifact))
                }
                if let model = event.model { Text("Model · \(model)") }
                if let tokens = event.tokens { Text("Tokens · \(tokens)") }
                if let cost = event.cost { Text("Cost · \(cost,format:.currency(code:"USD"))") }
                if let delay = event.latencyMs { Text("Latency · \(delay) ms") }
                if studio.state.job(event.job) != nil { NavigationLink("See assignment",value:Destination.run(event.job)) }
            }.navigationTitle("Event \(event.seq)")
        } else { MissingItem(noun:"Event") }
    }
}

struct FilePage: View {
    @Environment(Studio.self) private var studio
    let id: String
    @State private var bytes: Data?
    @State private var issue: String?
    @State private var saving = false
    private var record: Artifact? { studio.state.jobs.lazy.flatMap(\.artifacts).first { $0.id == id } }
    var body: some View {
        NativePage {
            if let record {
                Text(record.name).font(.title2)
                Text(record.type + " · " + ByteCountFormatter.string(fromByteCount:Int64(record.size),countStyle:.file)).foregroundStyle(.secondary)
                if let issue { Text(issue) }
                else if let bytes {
                    StatusWord(word:"verified")
                    Text(record.sha256).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Save file",systemImage:"arrow.down.doc") { saving = true }
                    if let text = String(data:bytes,encoding:.utf8) {
                        Text(text).font(.body.monospaced()).textSelection(.enabled)
                    } else if record.type.hasPrefix("image/") {
                        #if os(macOS)
                        if let image = NSImage(data:bytes) { Image(nsImage:image).resizable().scaledToFit() }
                        #else
                        if let image = UIImage(data:bytes) { Image(uiImage:image).resizable().scaledToFit() }
                        #endif
                    }
                } else { ProgressView("Verifying file…") }
            } else { MissingItem(noun:"File") }
        }
        .task(id:id) {
            guard let api = studio.api, let record else { return }
            do { bytes = try await api.artifact(record) } catch { issue = error.localizedDescription }
        }
        .fileExporter(isPresented:$saving,document:OfficeDocument(data:bytes ?? Data()),contentType:.data,
                      defaultFilename:(record?.name as NSString?)?.lastPathComponent) { result in
            if case .failure(let error) = result { studio.show("File not saved",error) }
        }.navigationTitle("File")
    }
}

struct OfficeDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data,.json]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}

struct ComparePage: View {
    @Environment(Studio.self) private var studio
    let primary, other: String
    @State private var fraction = 1.0
    var body: some View {
        NativePage {
            Text("Move through both histories by relative event position.").foregroundStyle(.secondary)
            Slider(value:$fraction, in:0...1) { Text("Trace position") }
            ForEach([primary,other],id:\.self) { id in
                if let job = studio.state.job(id), let team = studio.state.preset(job.preset) {
                    let trace = Trace(team,studio.state.events(in:id))
                    let n = max(0,trace.events.count-1)
                    let cursor = Binding(get:{Int((fraction * Double(n)).rounded())},set:{fraction = Double($0)/Double(max(n,1))})
                    NavigationLink(job.label,value:Destination.run(job.id)).font(.headline)
                    Text("\(job.model) · \(job.spent) tokens · \(trace.events.filter(\.reversal).count) corrections")
                    WovenTimeline(trace:trace,cursor:cursor)
                    if let item = trace.event(at:cursor.wrappedValue) {
                        NavigationLink(item.text.subject,value:Destination.event(item.id))
                    }
                    if !job.result.isEmpty { DisclosureGroup("Output") { Text(job.result).textSelection(.enabled) } }
                }
            }
        }.navigationTitle("Compare runs")
    }
}
