import SwiftUI

@main
struct AgencyApp: App {
    @State private var studio = Studio()
    @AppStorage(StudioAppearance.preference) private var look: StudioAppearance = .system
    #if os(macOS)
    @StateObject private var connection: AgencyConnection = {
        let env = ProcessInfo.processInfo.environment
        return AgencyConnection(orgID: env["AGENCY_ORG_ID"] ?? "default", baseDir: env["AGENCY_BASE_DIR"])
    }()
    #endif

    var body: some Scene {
        WindowGroup {
            StudioWindow()
                .environment(studio)
                .preferredColorScheme(look.scheme)
                #if os(macOS)
                .frame(minWidth: 680, minHeight: 520)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1230, height: 800)
        .windowToolbarStyle(.unified(showsTitle: false))
        #endif
        .commands { StudioCommands(studio: studio) }
        #if os(macOS)

        Window("Review decisions", id: "review") {
            StudioWindow(reviewOnly: true)
                .environment(studio)
                .preferredColorScheme(look.scheme)
                .frame(minWidth: 420, minHeight: 420)
        }.defaultSize(width: 560, height: 620)

        Window("Local IPC office", id: "ipc") {
            OfficeView().environmentObject(connection)
                .preferredColorScheme(look.scheme)
                .onAppear { connection.connect() }
                .onDisappear { connection.disconnect() }
                .frame(minWidth: 540, minHeight: 420)
        }.defaultSize(width: 820, height: 600)
        #else
        // Only a run identifier is used for restoration. Credentials and private
        // work never become window metadata, and visibility is checked afresh.
        WindowGroup("Assignment", id: "assignment", for: AssignmentWindow.self) { target in
            StudioWindow(initialJob: target.wrappedValue?.job)
                .environment(studio)
                .preferredColorScheme(look.scheme)
        }
        .commands { StudioCommands(studio: studio) }
        #endif
    }
}

struct AssignmentWindow: Codable, Hashable { let job: String }

struct DeskFocus: FocusedValueKey { typealias Value = Desk }
extension FocusedValues {
    var agencyDesk: Desk? {
        get { self[DeskFocus.self] }
        set { self[DeskFocus.self] = newValue }
    }
}

struct StudioCommands: Commands {
    let studio: Studio
    @FocusedValue(\.agencyDesk) private var desk
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        #if os(macOS)
        SidebarCommands()
        #endif
        CommandGroup(after: .newItem) {
            Button("New brief") { desk?.compose() }
                .keyboardShortcut("n", modifiers: [.command,.shift]).disabled(desk == nil || !studio.paired)
            Button("Talk to Director") { desk?.director(in: studio.state) }
                .keyboardShortcut("d", modifiers: [.command,.shift]).disabled(desk == nil || !studio.paired)
            Button("Refresh office") { Task { await studio.refresh(force: true) } }
                .keyboardShortcut("r").disabled(!studio.paired)
        }
        CommandMenu("Agency") {
            #if os(macOS)
            Button("Open review window") { openWindow(id: "review") }.keyboardShortcut("j",modifiers:[.command,.shift])
            Button("Local IPC monitor") { openWindow(id: "ipc") }.keyboardShortcut("i",modifiers:[.command,.shift])
            #else
            Button("Review decisions") { desk?.area = .decisions; desk?.reviewPath = [] }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(desk == nil || !studio.paired)
            #endif
            Divider()
            ForEach(Array(Area.allCases.enumerated()), id: \.element) { index, area in
                Button(area.rawValue) { desk?.area = area }
                    .keyboardShortcut(KeyEquivalent(Character(String(index+1))))
                    .disabled(desk == nil || !studio.paired)
            }
        }
    }
}

struct StudioWindow: View {
    @Environment(Studio.self) private var studio
    @Environment(\.colorScheme) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.scenePhase) private var phase
    @State private var desk = Desk()
    @State private var links = OfficeLinks()
    @State private var feedbackWindow = UUID()
    @State private var lastZone: UUID?
    var initialJob: String? = nil
    // The CLI can reopen a run or select a team. Links resolve against
    // the already-paired office, and can never supply access credentials.
    @State private var pendingLink: URL? = ProcessInfo.processInfo.environment["AGENCY_STUDIO_LINK"]
        .flatMap { URL(string: $0) }
    var reviewOnly = false
    private var palette: StudioInk { StudioInk(appearance,contrast) }

    var body: some View {
        @Bindable var shared = studio
        @Bindable var routing = links
        Group {
            if studio.paired {
                if desk.showSetup && !reviewOnly {
                    SetupView(studio:studio).id(studio.zone)
                } else {
                    StudioShell(reviewOnly: reviewOnly).id(studio.zone)
                }
            } else if !studio.wasRestored || studio.openingLocal {
                ProgressView("Opening your office…")
                    .frame(maxWidth:.infinity,maxHeight:.infinity).background(palette.paper)
            } else { PairOffice() }
        }
        .alert(item: $shared.notice) { item in
            Alert(title: Text(item.title), message: Text(item.text), dismissButton: .default(Text("OK")))
        }
        .sheet(item:$routing.request) { request in
            OfficeLinkSheet(request).editorSheet()
        }
        #if os(iOS)
        .modifier(DeskShortcutHandler(desk: desk, studio: studio, reviewOnly: reviewOnly))
        #endif
        .environment(links)
        .environment(desk)
        .environment(\.studioInk, palette)
        .tint(palette.relay)
        .onChange(of: phase, initial: true) {
            StudioFeedback.shared.window(feedbackWindow, active: phase == .active)
        }
        .onDisappear {
            StudioFeedback.shared.window(feedbackWindow, active:false)
            if studio.setupPresenter == feedbackWindow { studio.setupPresenter = nil }
        }
        .onChange(of: desk.showSetup) {
            if !desk.showSetup && studio.setupPresenter == feedbackWindow { studio.setupPresenter = nil }
        }
        .task { await studio.restore() }
        .task(id: "\(studio.zone)-\(phase == .active)-\(String(describing:studio.deviceModelAvailability))") {
            guard phase == .active, studio.paired else { return }
            await studio.refreshDeviceModel()
        }
        .task(id: "\(studio.zone)-\(phase == .active)") {
            guard phase == .active, studio.paired else { return }
            await studio.follow()
        }
        .onChange(of: studio.zone, initial: true) {
            guard lastZone != studio.zone else { return }
            let first = lastZone == nil
            lastZone = studio.zone
            if !first { desk = Desk() }
            if studio.paired, !reviewOnly, initialJob == nil, studio.setupPresenter == nil,
               studio.setupPreferences.shouldOffer() {
                studio.setupPresenter = feedbackWindow
                desk.showSetup = true
            }
            if studio.paired, let link = pendingLink {
                if !links.handle(link) { desk.inspect(link:link,in:studio.state) }
                pendingLink = nil
            } else if studio.paired, let initialJob, studio.state.job(initialJob) != nil {
                desk.select(job: initialJob)
            }
        }
        .onOpenURL { link in
            if links.handle(link) { return }
            if studio.paired { desk.inspect(link: link, in: studio.state) }
            else { pendingLink = link }
        }
        .focusedSceneValue(\.agencyDesk, reviewOnly || desk.showSetup ? nil : desk)
    }
}

struct StudioShell: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    var reviewOnly = false
    @State private var modalDirector: UUID?

    var body: some View {
        @Bindable var route = desk
        let modal = route.talk != nil && modalDirector == route.talk?.id
        Group {
            if reviewOnly {
                stack(.decisions, $route.reviewPath)
            } else {
                #if os(iOS)
                GeometryReader { space in
                    TabView(selection: $route.area) {
                        Tab("Office", systemImage: Area.office.symbol, value: Area.office) { stack(.office, $route.officePath) }
                        Tab("Rooms", systemImage: Area.rooms.symbol, value: Area.rooms) { stack(.rooms, $route.roomsPath) }
                        Tab("Teams", systemImage: Area.teams.symbol, value: Area.teams) { stack(.teams, $route.teamsPath) }
                        Tab("Review", systemImage: Area.decisions.symbol, value: Area.decisions) { stack(.decisions, $route.reviewPath) }
                            .badge(studio.state.pending.count)
                        Tab("Settings", systemImage: Area.settings.symbol, value: Area.settings) { stack(.settings, $route.settingsPath) }
                    }
                    .tabViewStyle(.sidebarAdaptable)
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory(isEnabled: space.size.width < 720 && route.area != .settings && route.talk == nil) {
                        DirectorAccessory()
                    }
                }
                #else
                GeometryReader { geometry in
                    stack(desk.area, path(desk.area))
                        .id(desk.area)
                        .toolbar {
                            if geometry.size.width > 907 {
                                ToolbarItem(placement: .navigation) {
                                    Signature()
                                        .foregroundStyle(ink.dark ? Color.white : Color(hex: 0x101114))
                                }
                                    .sharedBackgroundVisibility(.hidden)
                                    .visibilityPriority(.low)
                            }
                            ToolbarItem(placement: .principal) {
                                StudioSwitcher(compact: geometry.size.width < 930)
                            }
                            .sharedBackgroundVisibility(.hidden)
                            .visibilityPriority(.high)
                            ToolbarItem(placement: .primaryAction) {
                                OfficeMenu(compact: geometry.size.width < 1000)
                            }
                            .visibilityPriority(.low)
                        }
                        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                }
                #endif
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            if !studio.online {
                HStack(spacing: 13) {
                    Label("Offline · last snapshot", systemImage: "wifi.slash")
                        .font(.subheadline.weight(.medium))
                    Button("Reconnect") { Task { await studio.refresh(force: true) } }
                        .buttonStyle(.glass)
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(.regularMaterial, in: .capsule)
            }
        }
        // The real office stays interactive around the suspended strip.
        .disabled(modal)
        .allowsHitTesting(!modal)
        .accessibilityHidden(modal)
        .overlay {
            if let context = route.talk {
                TalkScreen(context: context, modalDirector: $modalDirector)
                    .id([context.room, context.job])
            }
        }
        .coordinateSpace(name: DirectorStage.space)
    }

    private func path(_ area: Area) -> Binding<[Destination]> {
        @Bindable var route = desk
        switch area {
        case .office: return $route.officePath
        case .rooms: return $route.roomsPath
        case .teams: return $route.teamsPath
        case .decisions: return $route.reviewPath
        case .settings: return $route.settingsPath
        }
    }

    private func stack(_ area: Area, _ path: Binding<[Destination]>) -> some View {
        NavigationStack(path: path) {
            Group {
                switch area {
                case .office: OfficeHome()
                case .rooms: RoomIndex()
                case .teams: TeamIndex()
                case .decisions: DecisionQueue()
                case .settings: SettingsPage()
                }
            }
            .navigationTitle(area == .office ? "" : area.rawValue)
            .inlineTitle()
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .run(let id): RunPage(id: id)
                case .room(let id): RoomPage(id: id)
                case .team(let id): TeamPage(id: id)
                case .member(let id): MemberPage(id: id)
                case .event(let id): EventPage(id: id)
                case .file(let id): FilePage(id: id)
                case .compare(let primary, let other): ComparePage(primary: primary, other: other)
                case .schedule: SchedulePage()
                case .models: ModelPage()
                case .voices: VoiceLibrary()
                case .devices: DevicesPage()
                case .hosting: HostingPage()
                }
            }
        }
    }
}

#if os(macOS)
/// A single toolbar across all Mac windows leaves the writing surface uninterrupted.
private struct StudioSwitcher: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var focus
    let compact: Bool

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Area.allCases) { area in
                let selected = area == desk.area
                Button {
                    if selected {
                        switch area {
                        case .office: desk.officePath = []
                        case .teams: desk.teamsPath = []
                        case .rooms: desk.roomsPath = []
                        case .decisions: desk.reviewPath = []
                        case .settings: desk.settingsPath = []
                        }
                    } else { desk.area = area }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: area.symbol).font(.system(size: 13, weight: .medium))
                        if !compact { Text(area.rawValue).font(.system(size: 13, weight: selected ? .semibold : .medium)) }
                        if area == .decisions && !studio.state.pending.isEmpty {
                            Text("\(studio.state.pending.count)").font(.caption2.bold()).monospacedDigit()
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.primary.opacity(0.14), in: .capsule)
                        }
                    }
                    .padding(.horizontal, compact ? 11 : 13)
                    .frame(minWidth: 36, minHeight: 31)
                    .background {
                        if selected {
                            Capsule().fill(.primary.opacity(0.115))
                                .matchedGeometryEffect(id: "area", in: focus)
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(area.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(area.rawValue)
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: desk.area)
    }
}

private struct OfficeMenu: View {
    @AppStorage(StudioAppearance.preference) private var look: StudioAppearance = .system
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @AppStorage(OfficeFinish.preference) private var finish: OfficeFinish = .limestone
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    let compact: Bool

    var body: some View {
        Menu {
            Text(studio.state.host)
            Text(studio.online ? (studio.state.localOnly ? "Local inference only" : "Hosted profiles enabled") : "Disconnected")
            Divider()
            Button("Refresh office", systemImage: "arrow.clockwise") { Task { await studio.refresh(force: true) } }
            Menu("Appearance", systemImage: "circle.lefthalf.filled") {
                Picker("Appearance", selection: $look.withCue(.mode)) {
                    ForEach(StudioAppearance.allCases) { option in Text(option.title).tag(option) }
                }.pickerStyle(.inline)
            }
            Menu("Window", systemImage: "circle.inset.filled") {
                Picker("Window", selection: $window.withCue(.mode)) {
                    ForEach(OfficeWindow.allCases) { view in
                        Label(view.name, systemImage: view.symbol).tag(view)
                    }
                }.pickerStyle(.inline)
            }
            Menu("Office finish", systemImage: "swatchpalette") {
                Picker("Finish", selection: $finish.withCue(.mode)) {
                    ForEach(OfficeFinish.allCases) { sample in
                        Label(sample.name, systemImage: sample.symbol).tag(sample)
                    }
                }.pickerStyle(.inline)
            }
            Button("Device access", systemImage: "ipad.and.iphone") { desk.settingsPath = [.devices]; desk.area = .settings }
            Button("Routing", systemImage: "cpu") { desk.settingsPath = [.models]; desk.area = .settings }
            if !studio.state.active.isEmpty {
                Section("In progress") {
                    ForEach(studio.state.active) { job in
                        Button("\(job.progress)% · \(job.label)") { desk.select(job: job.id) }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: studio.online ? "network" : "wifi.slash")
                if !compact { Text(studio.state.host).lineLimit(1).frame(maxWidth: 112) }
            }
        }
        .accessibilityLabel("Office connection, \(studio.state.host)")
        .help(studio.state.localOnly ? "Local inference only" : "Hosted profiles enabled")
    }
}
#endif

#if os(iOS)
/// Native tab-bar attachment follows the system's expanded and inline
/// placements. The button stays within thumb reach while viewing a run.
private struct DirectorAccessory: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        HStack(spacing: 12) {
            Button {
                desk.director(in: studio.state)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "waveform.circle.fill").font(.title2)
                    Text("Director").font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "phone").font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Talk to Director")
            .accessibilityHint("Opens the Director in the current room or assignment")
            if placement != .inline && !typeSize.isAccessibilitySize {
                Divider().frame(height: 22)
                Button { desk.compose() } label: {
                    Label("New brief", systemImage: "square.and.pencil")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }
}
#endif
