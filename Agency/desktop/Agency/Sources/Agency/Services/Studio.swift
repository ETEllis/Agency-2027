import Foundation
import Observation
import UserNotifications

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonempty: String? { trimmed.isEmpty ? nil : trimmed }
    var instant: Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(self))
            ?? (try? Date.ISO8601FormatStyle().parse(self))
    }
    var shortTime: String { instant?.formatted(date: .omitted, time: .standard) ?? self }
    var subject: String { String(split(separator: "\n").first ?? "").prefix(125).description }
}

extension OfficeState {
    func preset(_ id: String) -> Preset? { presets.first { $0.id == id } }
    func room(_ id: String) -> Room? { rooms.first { $0.id == id } }
    func job(_ id: String) -> Job? { jobs.first { $0.id == id } }
    func profile(_ id: String) -> ModelProfile? { profiles.first { $0.id == id } }
    func events(in id: String) -> [RunEvent] { events.filter { $0.job == id } }
    func decisions(in id: String) -> [Decision] { decisions.filter { $0.job == id } }
    func agent(_ id: String) -> Agent? {
        if let match = agents.first(where: { $0.id == id }) { return match }
        for team in presets {
            if let match = team.member(id) { return match }
        }
        return nil
    }
    /// Keep transport identifiers in the ledger and show human names on the surface.
    func participant(_ id: String, team: Preset? = nil) -> String {
        if id == "user" || id == "owner" { return "You" }
        if let device = devices.first(where: { $0.id == id }) { return device.name }
        if let person = team?.member(id) ?? agent(id) {
            if person.role.lowercased() == person.name.lowercased() { return person.name }
            return person.role + " · " + person.name
        }
        if let role = team?.role(of: id) { return role.name }
        if UUID(uuidString: id) != nil { return "Paired device" }
        return id.split(whereSeparator: { ".-_".contains($0) })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    func route(_ event: RunEvent, team: Preset? = nil) -> String {
        [event.actor, event.target].filter { !$0.isEmpty }
            .map { participant($0, team: team) }.joined(separator: " → ")
    }

    var pending: [Decision] { decisions.filter { $0.status == "pending" } }
    var latest: [Job] { jobs.sorted { $0.updated > $1.updated } }
    var active: [Job] { latest.filter { !$0.finished } }
    var available: [ModelProfile] { profiles.filter { !localOnly || $0.local } }
    var participants: [Agent] {
        var seen = Set<String>()
        return (agents + presets.flatMap(\.people)).filter { seen.insert($0.id).inserted }
    }
}

extension Preset {
    var people: [Agent] { roles.flatMap(\.partners) }
    func member(_ id: String) -> Agent? { people.first { $0.id == id } }
    func role(of id: String) -> OfficeRole? {
        roles.first { $0.id == id || $0.partners.contains(where: { $0.id == id }) }
    }
    var glyph: String {
        switch id {
        case "director": "headphones"
        case "pair": "chevron.left.forwardslash.chevron.right"
        case "studio": "point.3.connected.trianglepath.dotted"
        case "research": "books.vertical"
        case "launch": "megaphone"
        case "overnight": "moon.stars"
        case "life": "sun.max"
        case "inbox": "tray"
        case "operations": "briefcase"
        case "watch": "binoculars"
        case "checkout": "cart"
        case "solo": "person"
        default: "person.2"
        }
    }
}
extension Job {
    var finished: Bool { ["cancelled","failed","done"].contains(status) }
    var label: String { title.nonempty ?? brief.subject }
}

struct StudioNotice: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let text: String
}

@Observable @MainActor
final class Studio {
    private(set) var api: StudioAPI?
    private(set) var state = OfficeState()
    private(set) var device = PairedDevice()
    var owner: Bool { device.owner }
    private(set) var isValidating = false
    private(set) var online = false
    private(set) var wasRestored = false
    private(set) var openingLocal = false
    private(set) var lastUpdate: Date?
    private(set) var networkProblem: String?
    private(set) var sending = false
    private(set) var notifications = false
    private(set) var zone = UUID()
    var notice: StudioNotice?
    @ObservationIgnored private var etag: String?
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var mutation = UUID()
    @ObservationIgnored private var failedKeys: [String: String] = [:]
    @ObservationIgnored private var hasSavedIdentity = false
    @ObservationIgnored var setupPresenter: UUID?
    private(set) var usingEmbeddedDevice = false

    private(set) var usingNativeOffice = false
    private(set) var deviceModelIssue: String?
    private(set) var checkingDeviceModel = false
    @ObservationIgnored private var deviceModel: AppleModelBridge?
    var deviceModelAvailability: AppleModelBridge.Availability? {
        usingNativeOffice && owner ? .current : nil
    }

    /// Authority comes from the process we launched, never from seeing
    /// localhost in a pasted address or a remembered pairing.
    func refreshDeviceModel() async {
        guard let api, usingNativeOffice, owner, !checkingDeviceModel,
              let availability = deviceModelAvailability else { return }
        let session = zone
        guard availability == .ready else {
            if deviceModel != nil || state.profile("apple")?.ready == true {
                deviceModel?.stop()
                deviceModel = nil
                try? await api.registerAppleModel(nil)
                if zone == session { await refresh(force:true) }
            }
            return
        }
        if deviceModel?.running == true && state.profile("apple")?.ready == true { return }
        checkingDeviceModel = true
        defer { if zone == session { checkingDeviceModel = false } }
        deviceModel?.stop()
        let bridge = AppleModelBridge()
        deviceModel = bridge
        deviceModelIssue = nil
        do {
            let registration = try await bridge.start(context:AppleModelBridge.contextSize)
            guard zone == session, !Task.isCancelled else { bridge.stop(); return }
            try await api.registerAppleModel(registration)
            guard zone == session else { bridge.stop(); return }
            await refresh(force:true)
            guard zone == session else { bridge.stop(); return }
            if state.profile("apple")?.ready != true {
                deviceModelIssue = "The device model hasn’t finished connecting. Refresh to check again."
            }
        } catch {
            bridge.stop()
            guard session == zone else { return }
            deviceModel = nil
            deviceModelIssue = "Apple’s model couldn’t connect. Refresh to try again."
        }
    }

    private func detachDeviceModel() {
        if let deviceModel {
            deviceModel.stop()
            if let api, usingNativeOffice, owner {
                let local = StudioAPI(api.identity)
                Task {
                    try? await local.registerAppleModel(nil)
                    local.session.invalidateAndCancel()
                }
            }
        }
        deviceModel = nil
        usingNativeOffice = false
        deviceModelIssue = nil
        checkingDeviceModel = false
    }

    var paired: Bool { api != nil }
    var address: String { api?.identity.origin.absoluteString ?? "" }
    var canSubmit: Bool { paired && online && !sending }

    func restore() async {
        guard !wasRestored else { return }
        wasRestored = true
        #if os(macOS)
        let vars = ProcessInfo.processInfo.environment
        if let url = vars["AGENCY_STUDIO_URL"], let token = vars["AGENCY_STUDIO_TOKEN"],
           let identity = try? OfficeIdentity(url, token: token, pin: vars["AGENCY_STUDIO_PIN"] ?? "") {
            await connect(identity, remember: false)
            return
        }
        #endif
        hasSavedIdentity = UserDefaults.standard.bool(forKey: "hasPairing")
        if hasSavedIdentity, let remembered = OfficeIdentity.load() {
            await connect(remembered, remember: true, restoring: true)
            return
        }
        #if os(iOS)
        if !hasSavedIdentity { await openDeviceOffice() }
        #endif
        #if os(macOS)
        if !hasSavedIdentity, vars["AGENCY_STUDIO_URL"] == nil, vars["AGENCY_STUDIO_TOKEN"] == nil,
           PackagedOffice.shared.available { await openLocal() }
        #endif
    }

    #if os(iOS)
    func openDeviceOffice() async {
        guard !isValidating, !openingLocal, !paired else { return }
        openingLocal = true
        defer { openingLocal = false }
        if let identity = await DeviceOffice.startIfAvailable(), !Task.isCancelled, !paired {
            await connect(identity, remember:false, nativeOffice:true)
        }
    }
    #endif

    func connect(_ identity: OfficeIdentity, remember: Bool, restoring: Bool = false,
                 nativeOffice: Bool = false, configuration: URLSessionConfiguration = .ephemeral) async {
        guard !isValidating else { return }
        isValidating = true
        defer { isValidating = false }
        let candidate = StudioAPI(identity,configuration:configuration)
        do {
            guard let (snapshot, tag) = try await candidate.state(etag: nil) else {
                throw StudioError.issue("The office hasn’t supplied its first snapshot.")
            }
            let me: PairedDevice = try await candidate.fetch("me")
            if remember && !restoring {
                try identity.save()
                UserDefaults.standard.set(true, forKey: "hasPairing")
            } else if !remember && hasSavedIdentity {
                try OfficeIdentity.erase()
                UserDefaults.standard.removeObject(forKey: "hasPairing")
            }
            hasSavedIdentity = remember
            detachDeviceModel()
            api?.session.invalidateAndCancel()
            #if os(iOS)
            usingEmbeddedDevice = await DeviceOffice.isLocal(identity)
            usingNativeOffice = nativeOffice && usingEmbeddedDevice
            #else
            usingNativeOffice = nativeOffice && PackagedOffice.shared.owns(identity)
            #endif
            setupPresenter = nil
            zone = UUID()
            api = candidate
            device = me
            state = snapshot
            StudioFeedback.shared.reset(snapshot)
            etag = tag
            online = true
            lastUpdate = .now
            networkProblem = nil
            notifications = UserDefaults.standard.bool(forKey: "decisionNotices")
            failedKeys.removeAll()
        } catch {
            if !Task.isCancelled { show("Couldn’t open the office", error) }
        }
    }

    func disconnect() {
        detachDeviceModel()
        zone = UUID()
        setupPresenter = nil
        usingEmbeddedDevice = false
        api?.session.invalidateAndCancel()
        api = nil
        etag = nil
        online = false
        state = OfficeState()
        StudioFeedback.shared.reset()
        device = PairedDevice()
        networkProblem = nil
        lastUpdate = nil
        failedKeys.removeAll()
        mutation = UUID()
        sending = false
        checking = false
        if hasSavedIdentity {
            do {
                try OfficeIdentity.erase()
                hasSavedIdentity = false
                UserDefaults.standard.removeObject(forKey: "hasPairing")
            } catch { show("Saved pairing remains", error) }
        }
    }

    // Polling the canonical snapshot handles resumes, gaps and device handoffs.
    // Polls are read-only. Writes are sent once and never repeated on reconnect.
    func follow() async {
        let session = zone
        while !Task.isCancelled && session == zone && paired {
            await refresh()
            let period = !online ? 6 : (state.active.isEmpty ? 4 : 1)
            do { try await Task.sleep(for: .seconds(period)) } catch { return }
        }
    }

    func refresh(force: Bool = false) async {
        guard let api, force || !checking else { return }
        let session = zone
        checking = true
        defer { if session == zone { checking = false } }
        do {
            let changed = try await api.state(etag: force ? nil : etag)
            guard session == zone else { return }
            StudioFeedback.shared.observe(changed?.0, connected: online)
            if let (fresh, stamp) = changed, fresh.rev >= state.rev {
                if notifications {
                    let seen = Set(state.pending.map(\.id))
                    for item in fresh.pending where !seen.contains(item.id) { postDecision(item) }
                }
                if stamp != etag || state != fresh { state = fresh }
                etag = stamp
            }
            online = true
            lastUpdate = .now
            networkProblem = nil
        } catch {
            guard !Task.isCancelled, session == zone else { return }
            if error as? StudioError == .expired {
                disconnect()
                show("Pairing expired", error)
                return
            }
            online = false
            networkProblem = error.localizedDescription
        }
    }

    func show(_ title: String, _ error: Error) {
        notice = StudioNotice(title: title, text: error.localizedDescription)
    }

    @discardableResult
    func submit(_ action: OfficeAction) async -> OfficeReply? {
        guard let api, canSubmit else {
            notice = .init(title: "Action held", text: sending ? "Another request is in progress." : "Reconnect to the office. Your change hasn’t been sent.")
            return nil
        }
        let session = zone
        let request = UUID()
        mutation = request
        sending = true
        defer { if mutation == request { sending = false } }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let signature = OfficeIdentity.hash((try? encoder.encode(action)) ?? Data())
        let key = failedKeys[signature] ?? request.uuidString
        do {
            let response = try await api.send(action, key: key)
            guard session == zone else { return nil }
            failedKeys[signature] = nil
            if let cue = StudioCue.accepted(action.action) { StudioFeedback.shared.signal(cue) }
            await refresh(force: true)
            guard zone == session else { return nil }
            return response
        } catch {
            guard session == zone else { return nil }
            if error as? StudioError == .expired {
                disconnect()
                show("Pairing expired", error)
            } else if error is URLError || error is DecodingError {
                failedKeys[signature] = key
                notice = .init(title: "Confirmation interrupted", text: "Review the office before submitting again. No automatic retry was made.")
                await refresh(force: true)
            } else {
                if action.key?.nonempty != nil {
                    notice = .init(title:"Couldn’t save that connection", text:"Check the key, account and model, then try again.")
                } else { show("Office declined the request", error) }
            }
            return nil
        }
    }

    func requestNotifications(_ enabled: Bool) async {
        guard Bundle.main.bundleIdentifier != nil else {
            notice = .init(title: "Open the app bundle", text: "Decision notifications require the installed app.")
            return
        }
        do {
            if enabled {
                notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                if !notifications {
                    notice = .init(title: "Notifications are off", text: "You can allow Agency alerts in system settings.")
                }
            } else { notifications = false }
            UserDefaults.standard.set(notifications, forKey: "decisionNotices")
        } catch { show("Notifications unavailable", error) }
    }

    private func postDecision(_ item: Decision) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Agency needs your decision"
        content.body = "Open the review queue to see the proposed change."
        // The foreground receipt owns feedback. This alert is always silent.
        let request = UNNotificationRequest(identifier: "agency-" + item.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

enum Area: String, CaseIterable, Identifiable {
    case office = "Office", rooms = "Rooms", teams = "Teams", decisions = "Review", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .office: "house"
        case .rooms: "bubble.left.and.bubble.right"
        case .teams: "person.2"
        case .decisions: "checkmark.shield"
        case .settings: "gearshape"
        }
    }
}

enum Destination: Hashable {
    case run(String)
    case room(String)
    case team(String)
    case member(String)
    case event(String)
    case file(String)
    case compare(String, String)
    case schedule
    case models
    case voices
    case devices
    case hosting
}

/// Scene-local navigation state. It is independent of the arrangement and
/// remains valid when a fold, sidebar or keyboard changes the available space.
@MainActor @Observable
final class RunCursor {
    var graphMode = 0
    var eventID: String?
    var roleID: String?
    var playing = false
    private(set) var feedback = 0
    @ObservationIgnored private var lastStep: TimeInterval = -.infinity

    func index(in events: [RunEvent]) -> Int {
        if let eventID, let index = events.firstIndex(where: { $0.id == eventID }) { return index }
        return max(0, events.count - 1)
    }

    func scrub(to index: Int, in events: [RunEvent], time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard events.indices.contains(index) else { return }
        let changed = self.index(in: events) != index
        playing = false
        eventID = events[index].id
        if changed && time - lastStep >= 0.085 {
            lastStep = time
            feedback &+= 1
        }
    }

    func toggle(in events: [RunEvent]) {
        guard events.count > 1 else { return }
        if !playing && index(in: events) == events.count - 1 { eventID = events.first?.id }
        playing.toggle()
    }

    func advance(in events: [RunEvent]) {
        guard playing else { return }
        let next = index(in: events) + 1
        guard events.indices.contains(next) else { playing = false; return }
        eventID = events[next].id
        if next == events.count - 1 { playing = false }
    }

    func live() {
        eventID = nil
        roleID = nil
        playing = false
    }
}

@MainActor @Observable
final class Desk {
    var area = Area.office
    var officePath: [Destination] = []
    var roomsPath: [Destination] = []
    var teamsPath: [Destination] = []
    var reviewPath: [Destination] = []
    var settingsPath: [Destination] = []
    var selectedTeam = "director"
    var selectedModel = ""
    var showSetup = false
    var assignedRoom = ""
    var intent = ""
    var fieldNotes = FieldNotesDraft()
    var showingNotes = false
    func openNotes(in zone: UUID) {
        fieldNotes.open(in: .init(zone: zone, room: assignedRoom))
        showingNotes = true
    }
    var focus = UUID()
    var talk: TalkContext?
    var directorLifted = false
    var searching = false
    @ObservationIgnored private var selections: [String: RunCursor] = [:]

    func cursor(for job: String) -> RunCursor {
        if let current = selections[job] { return current }
        let cursor = RunCursor()
        selections[job] = cursor
        return cursor
    }

    var currentDestination: Destination? {
        switch area {
        case .office: officePath.last
        case .rooms: roomsPath.last
        case .teams: teamsPath.last
        case .decisions: reviewPath.last
        case .settings: settingsPath.last
        }
    }

    func director(in state: OfficeState) {
        switch currentDestination {
        case .run(let id):
            guard let record = state.job(id) else { return }
            talk = TalkContext(room: record.room, job: record.id)
        case .room(let id):
            guard state.room(id) != nil else { return }
            talk = TalkContext(room: id)
        default:
            talk = TalkContext(room: state.room(assignedRoom)?.id)
        }
    }

    func compose(team: String? = nil) {
        if let team { selectedTeam = team }
        officePath = []
        area = .office
        focus = UUID()
    }
    func select(job: String) {
        area = .office
        officePath = [.run(job)]
    }
    func open(room: String) {
        area = .rooms
        roomsPath = [.room(room)]
    }
    func inspect(link: URL, in office: OfficeState) {
        guard link.scheme == "agency", let id = link.pathComponents.last else { return }
        switch link.host {
        case "team" where office.preset(id) != nil: intent = ""; compose(team: id)
        case "room" where office.room(id) != nil: open(room: id)
        case "run" where office.job(id) != nil: select(job: id)
        default: break
        }
    }
}

struct TalkContext: Identifiable {
    let id = UUID()
    var room: String?
    var job: String?
    // Non-nil only for a deliberate press of a visible phone key.
    var handset: DirectorDock? = nil
    var direct: Bool { handset != nil }
}

#if os(macOS)
import AppKit
import Darwin

/// A packaged local office lives as long as its owning Mac app. Never present
/// a private credential to a listener that we didn't start ourselves.
@MainActor
final class PackagedOffice {
    static let shared = PackagedOffice()
    static let origin = "http://127.0.0.1:7463"
    private let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/agency")
    var available: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }
    private var process: Process?
    private var output: Pipe?
    private var lifetime: Pipe?
    private var identity: OfficeIdentity?
    private var observation: NSObjectProtocol?

    private init() {
        observation = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    static func workspace(near bundle: URL) -> URL? {
        let container = bundle.resolvingSymlinksInPath().deletingLastPathComponent()
        guard container.pathComponents.suffix(3) == ["artifacts", "apple", "mac"] else { return nil }
        let root = container.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: root.path),
              attributes[.ownerAccountID] as? NSNumber == NSNumber(value: getuid()),
              let permissions = attributes[.posixPermissions] as? NSNumber, permissions.intValue & 0o077 == 0,
              FileManager.default.fileExists(atPath: root.appendingPathComponent("review/site/index.html").path)
        else { return nil }
        return root
    }

    static func home(workspace: URL?, environment: [String:String], user: URL) -> URL {
        if let path = environment["AGENCY_STUDIO_HOME"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return workspace?.appendingPathComponent("private/my-office", isDirectory: true)
            ?? user.appendingPathComponent(".agency/studio", isDirectory: true)
    }

    func owns(_ candidate: OfficeIdentity) -> Bool {
        candidate == identity && process?.isRunning == true
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
        try? lifetime?.fileHandleForWriting.close()
        lifetime = nil
        output = nil
        process = nil
        identity = nil
    }

    func start() async throws -> OfficeIdentity {
        if let identity, process?.isRunning == true { return identity }
        stop()
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let work = Self.workspace(near: bundle)
        if work == nil, bundle.deletingLastPathComponent().pathComponents.suffix(3) == ["artifacts","apple","mac"] {
            throw StudioError.issue("Reconnect the drive containing Agency and check Files & Folders access for Agency. Your office will stay on that drive.")
        }
        var env = ProcessInfo.processInfo.environment
        let home = Self.home(workspace: work, environment: env, user: FileManager.default.homeDirectoryForCurrentUser)
        // Resolve first-use drive access before starting the readiness timer.
        // There is no fallback to another disk if access is declined.
        try await Task.detached {
            let files = FileManager.default
            do {
                try files.createDirectory(at:home, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
                let attributes = try files.attributesOfItem(atPath:home.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory,
                      attributes[.ownerAccountID] as? NSNumber == NSNumber(value:getuid()),
                      let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0,
                      files.isWritableFile(atPath:home.path) else { throw CocoaError(.fileWriteNoPermission) }
            } catch {
                throw StudioError.issue("Agency needs a writable, private folder for this office. Check access to the drive in Privacy & Security → Files & Folders, then try again.")
            }
        }.value
        try Task.checkCancellation()
        env.removeValue(forKey: "AGENCY_STUDIO_TOKEN")
        env.removeValue(forKey: "AGENCY_STUDIO_URL")
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["AGENCY_STUDIO_HOME"] = home.path
        let child = Process()
        child.executableURL = helper
        child.arguments = ["studio","serve","--listen","127.0.0.1:7463","--home",home.path]
        if let work {
            child.arguments?.append(contentsOf: ["--site",work.appendingPathComponent("review/site").path])
            child.currentDirectoryURL = work
            for (key,part) in ["GOCACHE":"cache/go", "XDG_CACHE_HOME":"cache/xdg", "GOPATH":"cache/gopath",
                               "TMPDIR":"tmp/", "GOTMPDIR":"tmp", "AGENCY_WHISPER_HELPER":"artifacts/agency-listen",
                               "AGENCY_WHISPER_MODEL":"cache/voice/ggml-base.en.bin"] {
                env[key] = work.appendingPathComponent(part).path
            }
            env["GOMAXPROCS"] = "2"
            env["GOMEMLIMIT"] = "256MiB"
            env["GOFLAGS"] = "-p=1"
            env["GOTELEMETRY"] = "off"
            env["AGENCY_LOCAL_MODEL"] = env["AGENCY_LOCAL_MODEL"] ?? "qwen3.5:0.8b"
            let lib = "/opt/homebrew/opt/ggml/libexec/"
            for (key,file) in ["AGENCY_WHISPER_CPU_BACKEND":"libggml-cpu-apple_m4.so",
                               "AGENCY_WHISPER_BLAS":"libggml-blas.so"] where FileManager.default.fileExists(atPath:lib+file) {
                env[key] = lib+file
            }
        }
        // Only this process holds the write end. If the UI crashes or is
        // force-quit, the bundled office sees EOF and closes its database.
        let owner = Pipe()
        env["AGENCY_STUDIO_LIFETIME"] = "parent-pipe"
        child.environment = env
        child.standardInput = owner
        child.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        child.standardOutput = pipe
        try child.run()
        process = child
        lifetime = owner
        output = pipe
        let fd = pipe.fileHandleForReading.fileDescriptor
        var banner = Data()
        do {
            let flags = fcntl(fd, F_GETFL)
            guard flags != -1, fcntl(fd,F_SETFL,flags | O_NONBLOCK) != -1 else {
                throw StudioError.issue("Couldn’t open the local office status stream.")
            }
            var bytes = [UInt8](repeating:0, count:4096)
            // The host emits its exact loopback address only after binding the
            // port and opening the database. Wait without blocking SwiftUI.
            for _ in 0..<200 {
                try Task.checkCancellation()
                guard child.isRunning else {
                    throw StudioError.issue("If you started Agency in Terminal, use Open the Mac app.command there, or stop that office and try again. Check that your office folder is writable.")
                }
                // Foundation read(upToCount:) can wait for an entire buffer
                // on a pipe. One nonblocking read accepts a partial line.
                let count = bytes.withUnsafeMutableBytes { buf in
                    Darwin.read(fd, buf.baseAddress, buf.count)
                }
                if count > 0 {
                    banner.append(contentsOf:bytes.prefix(count))
                    guard banner.count < 16384 else { break }
                    if String(decoding:banner,as:UTF8.self).contains("\n" + Self.origin + "\n") {
                        let file = home.appendingPathComponent("owner.token")
                        let meta = try FileManager.default.attributesOfItem(atPath:file.path)
                        guard meta[.type] as? FileAttributeType == .typeRegular,
                              meta[.ownerAccountID] as? NSNumber == NSNumber(value:getuid()),
                              let mode = meta[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0,
                              child.isRunning else { throw StudioError.issue("Check the access permissions of the office owner file.") }
                        let access = try OfficeIdentity(Self.origin,token:String(contentsOf:file,encoding:.utf8))
                        guard child.isRunning else { break }
                        identity = access
                        return access
                    }
                }
                try await Task.sleep(for:.milliseconds(50))
            }
            throw StudioError.issue("The local office didn’t finish starting. Check the drive and try again.")
        } catch {
            stop()
            throw error
        }
    }
}

extension Studio {
    func openLocal() async {
        guard !openingLocal, !isValidating else { return }
        openingLocal = true
        defer { openingLocal = false }
        do {
            let identity = try await PackagedOffice.shared.start()
            await connect(identity,remember:false,nativeOffice:true)
            if !paired { PackagedOffice.shared.stop() }
        } catch {
            if !Task.isCancelled { show("Couldn’t start the local office", error) }
        }
    }
}
#endif
