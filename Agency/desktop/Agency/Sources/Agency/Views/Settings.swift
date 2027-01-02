import SwiftUI

struct SettingsPage: View {
    @Environment(Desk.self) private var desk
    @AppStorage(StudioAppearance.preference) private var appearance: StudioAppearance = .system
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @Environment(Studio.self) private var studio
    @State private var askToDisconnect = false
    @State private var askPolicy = false
    @State private var newPolicy = true

    @ViewBuilder private var appearanceSettings: some View {
        let choices = Picker("Appearance", selection: $appearance.withCue(.mode)) {
            ForEach(StudioAppearance.allCases) { option in Text(option.title).tag(option) }
        }
        if typeSize.isAccessibilitySize { choices.pickerStyle(.menu) }
        else { choices.pickerStyle(.segmented) }
    }

    @AppStorage(OfficeWindow.pauseKey) private var still = false

    @ViewBuilder private var windowSettings: some View {
        Picker("View", selection: $window.withCue(.mode)) {
            ForEach(OfficeWindow.allCases) { view in
                Label(view.name, systemImage: view.symbol).tag(view)
            }
        }.pickerStyle(.menu)
        Toggle("Pause scenery", isOn: $still)
    }

    var body: some View {
        Form {
            Section {
                Button {
                    desk.showSetup = true
                } label: {
                    Label(studio.owner ? "Set up models and voice" : "Set up this device",systemImage:"slider.horizontal.3")
                }
                if studio.owner {
                    NavigationLink {
                        ContactDesk(studio:studio).id(studio.zone)
                    } label: {
                        Label("Contact Desk · Email, texts and calls",systemImage:"tray.full")
                    }
                }
            }
            Section {
                LabeledContent("Office",value:studio.state.host)
                LabeledContent("Device",value:studio.device.name)
                LabeledContent("Access",value:studio.owner ? "Owner" : "Selected rooms")
                DisclosureGroup("Connection details") {
                    LabeledContent("Endpoint") { Text(studio.address).textSelection(.enabled) }
                    if let key = studio.api?.identity.fingerprint, !key.isEmpty {
                        LabeledContent("Certificate") { Text(key).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                }
                if let updated = studio.lastUpdate {
                    LabeledContent("Checked") { Text(updated,style:.time) }
                }
                if let issue = studio.networkProblem { Text(issue).foregroundStyle(.secondary) }
                Button("Check connection") { Task { await studio.refresh(force:true) } }
            } header: { Text("Connected host") } footer: {
                Text("Your office keeps the ledger on this host. Remote devices need a secure connection to it.")
            }
            Section {
                appearanceSettings
                windowSettings
                FinishSwatches()
            } header: {
                Text("Office finish")
            } footer: {
                Text("These choices stay on this device. System follows your current appearance.")
            }
            FeedbackSettings()
            Section("Work") {
                NavigationLink(value:Destination.schedule) { Label("Schedules and triggers",systemImage:"alarm") }
                NavigationLink(value:Destination.models) { Label("Models and routing",systemImage:"cpu") }
                NavigationLink(value:Destination.voices) { Label("Voices and playback",systemImage:"waveform") }
                NavigationLink(value:Destination.hosting) { Label("Keep working while I’m away",systemImage:"moon.stars") }
                NavigationLink(value:Destination.devices) { Label("Devices and access",systemImage:"ipad.and.iphone") }
            }
            Section {
                Toggle("Allow only local inference",isOn:Binding(get:{ studio.state.localOnly },set:{ desired in
                    newPolicy = desired
                    askPolicy = true
                })).disabled(!studio.owner || !studio.canSubmit)
            } footer: {
                Text("Local means the machine running the office. Hosted models and voices can send content to a provider and incur usage charges.")
            }
            Section {
                Toggle("Notify me when a decision arrives",isOn:Binding(get:{ studio.notifications },set:{ enabled in
                    Task { await studio.requestNotifications(enabled) }
                }))
            } footer: {
                Text("Alerts are generated on this device while Agency is connected. Review catches up every time you return.")
            }
            Section {
                Button("Disconnect this device",role:.destructive) { askToDisconnect = true }
            } footer: {
                Text("This closes the session and removes its saved token. Revoke the device on the host to invalidate access.")
            }
        }.formStyle(.grouped)
        .confirmationDialog("Disconnect from \(studio.state.host)?",isPresented:$askToDisconnect) {
            Button("Disconnect",role:.destructive) { studio.disconnect() }
        } message: { Text("Unsaved drafts in these windows will close. Jobs on the host continue.") }
        .confirmationDialog(newPolicy ? "Limit inference to this host?" : "Allow hosted profiles?",isPresented:$askPolicy) {
            Button(newPolicy ? "Keep inference local" : "Allow hosted profiles") {
                Task { await studio.submit(.init(action:"localOnly",enabled:newPolicy)) }
            }
        } message: {
            Text(newPolicy ? "Running jobs using remote models may pause." : "This allows the office to access configured hosted providers. Usage charges may apply.")
        }
    }
}

struct DevicesPage: View {
    @Environment(OfficeLinks.self) private var links
    @Environment(Studio.self) private var studio
    @State private var pairing = false
    @State private var target: PairedDevice?

    var body: some View {
        Form {
            Section {
                if studio.owner {
                    Button("Link my device",systemImage:"qrcode") { links.invite() }
                }
                Button("Connect another office",systemImage:"link") { links.receive() }
            }
            Section("Your access") {
                LabeledContent(studio.device.name,value:studio.owner ? "Owner" : "Limited")
                if !studio.owner {
                    ForEach(studio.state.rooms) { room in Label(room.name,systemImage:"lock") }
                }
            }
            if studio.owner {
                Section("Device tokens") {
                    ForEach(studio.state.devices) { device in
                        VStack(alignment:.leading,spacing:8) {
                            HStack {
                                Text(device.name).font(.headline)
                                if device.id == studio.device.id { Text("This device").font(.caption) }
                                Spacer()
                                if device.revoked { Text("Revoked") }
                                else if device.id != "owner" {
                                    Button("Revoke",role:.destructive) { target = device }
                                }
                            }
                            Text(device.owner ? "All rooms and settings" : device.rooms.map { studio.state.room($0)?.name ?? $0 }.joined(separator:", "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Button("Pair a device",systemImage:"plus") { pairing = true }
                }
            }
        }.formStyle(.grouped).navigationTitle("Devices").inlineTitle()
            .sheet(isPresented:$pairing) { PairDevice().editorSheet() }
            .confirmationDialog("Revoke access?",isPresented:Binding(get:{target != nil},set:{ if !$0 {target = nil} }),presenting:target) { item in
                Button("Revoke \(item.name)",role:.destructive) {
                    Task { await studio.submit(.init(action:"revoke",id:item.id)) }
                }
            } message: { _ in Text("The device token will stop working and its ongoing jobs may pause.") }
    }
}

struct PairDevice: View {
    @Environment(Studio.self) private var studio
    @State private var name = ""
    @State private var rooms = Set<String>()
    @State private var owner = false
    @State private var pending = false
    @State private var token = ""
    var body: some View {
        NavigationStack {
            Form {
                if token.isEmpty {
                    TextField("Device name",text:$name)
                    Toggle("Grant full owner access",isOn:$owner)
                    if owner {
                        Text("Owners can review decisions, change all settings and grant other devices access.").foregroundStyle(.secondary)
                    } else {
                        Section("Allow only these rooms") {
                            ForEach(studio.state.rooms) { room in
                                Toggle(room.name,isOn:Binding(get:{rooms.contains(room.id)},set:{on in
                                    if on { rooms.insert(room.id) } else { rooms.remove(room.id) }
                                }))
                            }
                        }
                    }
                    Button("Generate device token") { pending = true }
                        .disabled(name.trimmed.isEmpty || (!owner && rooms.isEmpty) || !studio.canSubmit)
                } else {
                    Section("Copy once") {
                        Text("Enter this token in Agency on the new device. Keep it private. Use the host’s HTTPS address and verify any private certificate fingerprint.")
                        Text(token).font(.body.monospaced()).textSelection(.enabled).privacySensitive()
                        if let pin = studio.api?.identity.fingerprint, !pin.isEmpty {
                            Text(pin).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Pair a device").inlineTitle().toolbar { SheetTitle() }
                .confirmationDialog("Grant \(name) \(owner ? "owner" : "room") access?",isPresented:$pending) {
                    Button("Generate token") {
                        Task {
                            let reply = await studio.submit(.init(action:"pair",name:name.trimmed,rooms:owner ? [] : rooms.sorted(),owner:owner))
                            if let reply {
                                if let received = reply.token { token = received }
                                else { studio.notice = .init(title:"Token already issued",text:"Revoke the earlier device and generate a fresh token.") }
                            }
                        }
                    }
                }
        }
    }
}

struct ModelPicker: View {
    @Environment(Studio.self) private var studio
    @Binding var selected: String
    var inherit = false
    var label = "Model"
    var empty = "Inherit"
    var body: some View {
        Picker(label,selection:$selected) {
            if inherit { Text(empty).tag("") }
            ForEach(studio.state.available.filter { studio.owner || $0.local }) { model in
                Text(model.name + (model.local ? " · Local" : " · Hosted")).tag(model.id)
            }
            if !selected.isEmpty && studio.state.available.allSatisfy({$0.id != selected}) {
                Text("\(selected) · Unavailable").tag(selected)
            }
        }
    }
}

/// Provider metadata varies by account, endpoint and model. An old saved
/// selection may remain visible, but never becomes a guessed option.
struct EffortPicker: View {
    @Environment(Studio.self) private var studio
    @Binding var effort: String
    var inherit = false
    var connection: ModelProfile?
    var secret: String = ""
    @State private var match: SetupCatalog.Model?
    @State private var issue: String?
    @State private var checking = false
    @State private var sequence = UUID()
    @State private var confirmation = false

    private var identity: [String] {
        guard let connection else { return [] }
        return [connection.id,connection.provider,connection.model,connection.baseURL]
    }
    private var local: Bool {
        guard let p = connection, let provider = SetupProvider(rawValue:p.provider) else { return false }
        return !provider.isHosted(p.baseURL,model:p.model)
    }
    private var choices: [String] { match?.levels ?? [] }
    var body: some View {
        Picker("Reasoning",selection:Binding(get:{ effort.isEmpty ? "auto" : effort },set:{effort = $0})) {
            if inherit { Text("Inherit").tag("inherit") }
            Text("Automatic").tag("auto")
            ForEach(choices,id:\.self) { value in
                Text(match?.levelLabel(value,provider:connection?.provider ?? "") ?? value).tag(value)
            }
            if !effort.isEmpty && !["inherit","auto"].contains(effort) && !choices.contains(effort) {
                Text("\(effort.capitalized) · Saved").tag(effort).disabled(true)
            }
        }
        if let p = connection, !p.model.trimmed.isEmpty, studio.owner {
            if let selected = match {
                if choices.isEmpty { Text("This model reports no reasoning controls.").font(.footnote) }
                else if let value = selected.defaultEffort?.nonempty {
                    Text("Default · \(selected.levelLabel(value,provider:p.provider))").font(.footnote)
                }
            }
            if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            Button(checking ? "Checking…" : "Check reasoning options",systemImage:"arrow.clockwise") {
                if local { load(p) } else { confirmation = true }
            }
            .disabled(checking || !studio.online || (!local && studio.state.localOnly))
            .confirmationDialog("Check this model with \(p.provider)?",isPresented:$confirmation,titleVisibility:.visible) {
                Button("Read model information") { load(p) }
            } message: {
                Text("This contacts the provider to read model capabilities. No prompt is sent.")
            }
        }
        Color.clear.frame(height:0)
            .onChange(of:identity) { reset() }
            .onChange(of:secret) { reset() }
            .onDisappear { reset() }
    }

    private func reset() {
        sequence = UUID()
        match = nil
        issue = nil
        checking = false
    }
    private func load(_ profile: ModelProfile) {
        guard let api = studio.api, studio.owner, !checking else { return }
        reset()
        checking = true
        let id = sequence, zone = studio.zone
        let saved = studio.state.profile(profile.id)
        let profileID = saved?.provider == profile.provider && saved?.baseURL == profile.baseURL ? profile.id : ""
        let entered = secret
        Task {
            defer { if id == sequence { checking = false } }
            do {
                let models = try await api.setupModels(profile.provider,address:profile.baseURL,
                    secret:entered,profileID:profileID,model:profile.model)
                guard id == sequence, studio.zone == zone else { return }
                match = models.first { $0.id == profile.model }
                if match == nil { issue = "No matching model was reported." }
            } catch {
                if id == sequence && studio.zone == zone { issue = error.localizedDescription }
            }
        }
    }
}

struct ModelPage: View {
    @Environment(Desk.self) private var desk
    @Environment(Studio.self) private var studio
    @State private var editing: ModelProfile?
    @State private var selection: ModelProfile?
    @State private var checked: [String:String] = [:]
    @State private var names: [String:[String]] = [:]
    @State private var testing = false
    private var providers: [ModelProfile] { studio.state.profiles }
    var body: some View {
        Form {
            Section {
                Text(studio.state.localOnly ? "Only local profiles may run. Routing stays on the office host." : "Hosted profiles are enabled. Usage may incur charges.")
                if studio.owner {
                    Button("Set up a connection",systemImage:"plus") { desk.showSetup = true }
                    Button("Enter a profile manually") {
                        let provider = studio.usingEmbeddedDevice ? "responses" : "ollama"
                        editing = ModelProfile(provider:provider,context:4096,concurrency:1)
                    }
                }
            }
            ForEach(providers) { model in
                Section {
                    if model.id == studio.preferredModel && model.ready {
                        Label("Default for new briefs",systemImage:"checkmark.circle")
                    }
                    if model.provider == "apple" || model.provider == "starter" {
                        Label(model.ready ? "Ready to use locally" : "Unavailable on this device",systemImage:"lock.fill")
                    } else {
                        LabeledContent("Provider",value:model.provider)
                    }
                    LabeledContent("Model",value:model.model)
                    if !model.baseURL.isEmpty { LabeledContent("Endpoint",value:model.baseURL) }
                    LabeledContent("Routing",value:model.local ? "Host" : "Hosted")
                    LabeledContent("Effort",value:(model.effort.nonempty ?? "Default")+" → "+(model.effectiveEffort.nonempty ?? "Default"))
                    LabeledContent("Context",value:"\(model.context) tokens")
                    LabeledContent("Parallel requests",value:String(model.concurrency))
                    LabeledContent("Tools",value:model.tools ? "Enabled" : "Off")
                    if model.inputPrice > 0 || model.outputPrice > 0 {
                        LabeledContent("Input / output",value:"\(model.inputPrice) / \(model.outputPrice)")
                    }
                    if let result = checked[model.id] { Text(result).textSelection(.enabled) }
                    if studio.owner {
                        HStack {
                            Button("Test") { begin(model,testing:true) }
                            if model.provider != "apple" && model.provider != "starter" {
                                Button("Discover") { begin(model,testing:false) }
                                Button("Edit") { editing = model }
                            }
                        }.buttonStyle(.bordered).disabled(!studio.canSubmit || (!model.local && studio.state.localOnly))
                        if model.ready, model.id != studio.state.defaultModel, model.local || !studio.state.localOnly {
                            Button("Use for new briefs") {
                                Task {
                                    guard await studio.submit(.init(action:"defaultModel",model:model.id)) != nil else { return }
                                    desk.selectedModel = model.id
                                }
                            }.disabled(!studio.canSubmit)
                        }
                        if let discovered = names[model.id] {
                            DisclosureGroup("\(discovered.count) available models") {
                                ForEach(discovered,id:\.self) { item in
                                    Button(item) {
                                        var copy = model
                                        if copy.model != item { copy.effort = "auto" }
                                        copy.model = item
                                        editing = copy
                                    }
                                }
                            }
                        }
                    }
                } header: { Text(model.name) }
            }
        }.formStyle(.grouped).navigationTitle("Models").inlineTitle()
            .sheet(item:$editing) { model in ModelEditor(original:model).editorSheet() }
            .confirmationDialog("Contact \(selection?.provider ?? "the provider")?",isPresented:Binding(get:{selection != nil},set:{if !$0 {selection = nil}}),presenting:selection) { value in
                Button(testing ? "Test profile" : "Discover models") { connect(value,useProbe:testing) }
            } message: { _ in Text("This contacts a hosted service. A model request may count toward your plan or incur charges.") }
    }
    private func begin(_ model: ModelProfile,testing: Bool) {
        if model.local { connect(model,useProbe:testing) }
        else { self.testing = testing; selection = model }
    }
    private func connect(_ model: ModelProfile,useProbe: Bool) {
        Task {
            checked[model.id] = nil
            guard let result = await studio.submit(.init(action:useProbe ? "test" : "discover",model:model.id)) else { return }
            if useProbe { checked[model.id] = result.text ?? "The profile responded." }
            else { names[model.id] = result.models ?? [] }
        }
    }
}

struct ModelEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Studio.self) private var studio
    let original: ModelProfile
    @State private var model = ModelProfile()
    @State private var key = ""
    @State private var confirm = false
    @State private var lookup = SetupLookup<[SetupCatalog.Model]>()
    private var service: SetupProvider? { .init(rawValue:model.provider) }
    private var needsAccess: Bool {
        studio.state.localOnly && service?.isHosted(model.baseURL,model:model.model) != false
    }
    private var keyProblem: String? {
        guard let service, let secret = key.nonempty else { return nil }
        return service.keyWarning(secret,address:model.baseURL.trimmed)
    }
    private func changeKey(_ input: String) {
        guard key != input else { return }
        lookup.clear()
        key = input
        model.effort = "auto"
        guard let secret = key.nonempty, let service, keyProblem == nil,
              !needsAccess, let api = studio.api, studio.owner, service != .codex, service.accepts(model.baseURL) else { return }
        let address = model.baseURL, zone = studio.zone
        lookup.load(failure:"Couldn’t load the models for this key. Check your connection or enter a model manually.") {
            guard studio.zone == zone, !needsAccess, service.id == model.provider,
                  address == model.baseURL, key.trimmed == secret else { throw CancellationError() }
            let list = try await api.setupModels(service.id,address:address,secret:secret)
            guard studio.zone == zone, !needsAccess, service.id == model.provider,
                  address == model.baseURL, key.trimmed == secret else { throw CancellationError() }
            return list
        } apply: { list in
            if !list.contains(where:{ $0.id == model.model }) { model.model = list.first?.id ?? "" }
            if model.name.trimmed.isEmpty { model.name = list.first { $0.id == model.model }?.label ?? "" }
        }
    }
    @ViewBuilder private var accountModels: some View {
        if let problem = keyProblem ?? lookup.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
        if lookup.loading { ProgressView("Checking your models…") }
        if let models = lookup.result, !models.isEmpty {
            Picker("Model",selection:Binding(get:{ model.model },set:{ id in
                model.model = id
                model.effort = "auto"
            })) {
                if !models.contains(where:{ $0.id == model.model }) {
                    Text(model.model.nonempty ?? "Choose a model").tag(model.model)
                }
                ForEach(models) { option in Text(option.label).tag(option.id) }
            }
            if let match = models.first(where:{ $0.id == model.model }) {
                if match.levels.isEmpty { Text("This model manages reasoning automatically.").font(.footnote) }
                else {
                    Picker("Reasoning",selection:$model.effort) {
                        Text(match.supportedDefault.map { "Automatic · " + match.levelLabel($0,provider:model.provider) } ?? "Automatic").tag("auto")
                        ForEach(match.levels,id:\.self) { level in Text(match.levelLabel(level,provider:model.provider)).tag(level) }
                    }.id(model.model)
                }
            }
        }
    }
    private let catalog = ["ollama","lmstudio","mlx","codex","openai","responses","anthropic","gemini","openrouter","compatible"]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Display name",text:$model.name)
                    Picker("Provider",selection:$model.provider) {
                        ForEach(catalog,id:\.self) { Text($0 == "codex" ? "ChatGPT via Codex" : $0).tag($0) }
                    }.onChange(of:model.provider) { old,new in
                        if !old.isEmpty && old != new {
                            lookup.clear()
                            model.baseURL = ""
                            key = ""
                            model.model = ""
                            model.effort = "auto"
                        }
                    }
                    TextField("Model ID",text:Binding(get:{model.model},set:{ next in
                        model.model = next
                        model.effort = "auto"
                    })).rawInput()
                    if model.provider == "codex" {
                        Text("Choose Set up a connection to sign in with ChatGPT and see the models available to this office.").font(.footnote)
                    } else {
                        TextField("Base URL or provider default",text:Binding(get:{model.baseURL},set:{ next in
                            lookup.clear()
                            model.baseURL = next
                            model.effort = "auto"
                            key = ""
                        })).rawInput()
                        if needsAccess {
                            Text("Allow online services to check this account. Requests can use your plan or credits.").font(.footnote)
                            Button("Allow online services") {
                                Task { await studio.submit(.init(action:"localOnly",enabled:false)) }
                            }.disabled(!studio.canSubmit)
                        } else {
                            let destination = URLComponents(string:model.baseURL)?.host ?? service?.name ?? model.provider
                            SecureField("New API key if required",text:Binding(get:{key},set:changeKey))
                                .rawInput().privacySensitive().disabled(service?.accepts(model.baseURL) != true)
                            Text("Pasting a key checks models at \(destination). Save to store it with this office.").font(.footnote)
                            accountModels
                        }
                    }
                }
                DisclosureGroup("Advanced") {
                    if lookup.result?.contains(where:{ $0.id == model.model }) != true && keyProblem == nil {
                        EffortPicker(effort:$model.effort,connection:model,secret:key)
                    }
                    Toggle("Tools available",isOn:$model.tools)
                    Stepper("Parallel requests · \(model.concurrency)",value:$model.concurrency,in:1...32)
                    LabeledContent("Context") { TextField("Tokens",value:$model.context,format:.number) }
                    LabeledContent("Input price") { TextField("Input",value:$model.inputPrice,format:.number) }
                    LabeledContent("Output price") { TextField("Output",value:$model.outputPrice,format:.number) }
                }
            }.formStyle(.grouped).navigationTitle("Model profile").inlineTitle()
                .onAppear { model = original }
                .onDisappear { lookup.clear(); key = "" }
                .onChange(of:needsAccess) { if needsAccess { lookup.clear(); key = "" } }
                .toolbar {
                    SheetTitle()
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Save") { confirm = true }
                            .disabled(!studio.canSubmit || lookup.loading || keyProblem != nil || model.model.trimmed.isEmpty || model.name.trimmed.isEmpty)
                    }
                }
                .confirmationDialog("Save this model connection?",isPresented:$confirm) {
                    Button("Save profile") {
                        Task {
                            guard keyProblem == nil, !lookup.loading else { return }
                            let reply = await studio.submit(.init(action:"profile",profile:model,key:key.nonempty))
                            key = ""
                            if reply != nil { dismiss() }
                        }
                    }
                } message: { Text("Jobs using a changed profile may pause until you review them.") }
        }
    }
}

extension Job {
    func canContinue(owner: Bool, node: String, hasConflict: Bool) -> Bool {
        owner && !hasConflict && status == "done" && !id.isEmpty && revision > 0
            && guestOnly != true && transferTo?.nonempty == nil && transferID?.nonempty == nil
            && !node.isEmpty && home == node && source?.hasPrefix("schedule/") != true
    }
}

extension StudioAPI {
    /// A synchronized copy can be read on either office. Only its current
    /// authority can take responsibility for future assignments.
    func canContinue(_ job: Job) async throws -> Bool {
        struct Exchange: Decodable, Sendable { let node: String }
        struct Conflict: Decodable, Sendable {}
        async let host: Exchange = fetch("exchange")
        async let pending: [String:Conflict] = fetch("conflicts")
        return try await job.canContinue(owner:true,node:host.node,hasConflict:pending[job.id] != nil)
    }
}

extension WakeSchedule {
    var linked: Bool { sourceJob?.nonempty != nil }
    var automatic: Bool { !paused && trigger != "manual" }
    var requiresApproval: Bool { linked && automatic }
    var resumesLinkedWork: Bool { linked && paused }

    static func continuing(_ job: Job,in state: OfficeState) -> Self {
        if let saved = state.schedules.first(where:{ $0.sourceJob == job.id }) { return saved }
        var result = Self(name:job.label,preset:job.preset,room:job.room,brief:job.brief,
                          zone:TimeZone.current.identifier,model:job.model,trigger:"manual",budget:job.budget)
        result.sourceJob = job.id
        result.sourceVersion = job.revision
        return result
    }
    func matchesOriginal(in state: OfficeState) -> Bool {
        guard let original = sourceJob?.nonempty else { return true }
        guard let job = state.job(original) else { return false }
        return sourceVersion == job.revision && job.status == "done" && job.guestOnly != true
            && job.transferTo?.nonempty == nil && job.transferID?.nonempty == nil
            && job.source?.hasPrefix("schedule/") != true && room == job.room
            && preset == job.preset && model == job.model && budget == job.budget
    }
    func saveAction(approved: Bool) -> OfficeAction? {
        guard !requiresApproval || approved else { return nil }
        return .init(action:"schedule",approve:requiresApproval ? true : nil,schedule:self)
    }
    func toggleAction(approved: Bool) -> OfficeAction? {
        guard !resumesLinkedWork || approved else { return nil }
        return .init(action:"toggleSchedule",id:id,approve:resumesLinkedWork ? true : nil)
    }

    static func whenLabel(_ trigger: String) -> String {
        switch trigger {
        case "manual": "Only when I ask"
        case "time", "": "On a schedule"
        case "message": "When someone sends a message"
        case "received": "When this room receives work"
        case "inbound": "When an email, text or call arrives"
        case "context": "When a message or new context arrives"
        case "approval": "After an approval"
        case "complete": "When another assignment finishes"
        case "failed": "When another assignment fails"
        case "evidence": "When new evidence arrives"
        case "parent": "After another schedule"
        default: trigger.capitalized
        }
    }
    var timing: String {
        if parent?.nonempty != nil { return Self.whenLabel("parent") }
        if !trigger.isEmpty { return Self.whenLabel(trigger) }
        switch interval {
        case 0: return "Once"
        case 3_600: return "Hourly"
        case 86_400: return "Daily"
        case 604_800: return "Weekly"
        default: return "Every \(interval / 60) minutes"
        }
    }
}

struct SchedulePage: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @State private var selected: WakeSchedule?
    @State private var waking: WakeSchedule?
    @State private var resuming: WakeSchedule?
    var body: some View {
        Form {
            if studio.owner {
                Button("Schedule work",systemImage:"plus") {
                    selected = WakeSchedule(preset:"director",zone:TimeZone.current.identifier,model:studio.preferredModel)
                }
            }
            if studio.state.schedules.isEmpty { Text("No scheduled work yet.") }
            ForEach(studio.state.schedules) { wake in
                Section(wake.name) {
                    Text(wake.brief)
                    if let source = wake.sourceJob, let job = studio.state.job(source) {
                        NavigationLink("Original assignment",value:Destination.run(job.id))
                    }
                    LabeledContent("When",value:wake.timing)
                    if let at = wake.at.instant, !wake.paused {
                        LabeledContent("Next",value:at.formatted(date:.abbreviated,time:.shortened))
                    }
                    if let last = wake.last { LabeledContent("Last wake",value:last) }
                    LabeledContent("Zone",value:wake.zone)
                    if studio.owner {
                        HStack {
                            Button(wake.paused ? "Resume" : "Pause") {
                                if wake.resumesLinkedWork { resuming = wake }
                                else if let change = wake.toggleAction(approved:false) {
                                    Task { await studio.submit(change) }
                                }
                            }
                            Button("Wake") { waking = wake }.disabled(wake.paused)
                            Button("Edit") { selected = wake }
                        }.buttonStyle(.bordered).disabled(!studio.canSubmit)
                    }
                    let history = studio.state.latest.filter { $0.source == "schedule/" + wake.id }
                    if !history.isEmpty {
                        DisclosureGroup("History") {
                            ForEach(history) { RunLink(job:$0) }
                        }
                    }
                }
            }
        }.formStyle(.grouped).navigationTitle("Schedules").inlineTitle()
            .sheet(item:$selected) { item in ScheduleEditor(initial:item).editorSheet() }
            .confirmationDialog("Resume this work?",isPresented:Binding(get:{resuming != nil},set:{if !$0 {resuming = nil}}),
                                titleVisibility:.visible,presenting:resuming) { item in
                Button("Resume work") {
                    guard studio.state.schedules.first(where:{ $0.id == item.id }) == item,
                          let action = item.toggleAction(approved:true) else { return }
                    Task { await studio.submit(action) }
                }
            } message: { item in
                Text("\(item.name) · \(item.timing). Online requests can use credits or incur charges.")
            }
            .confirmationDialog("Wake this team now?",isPresented:Binding(get:{waking != nil},set:{ if !$0 { waking = nil } }),presenting:waking) { item in
                Button("Start run") {
                    Task {
                        if let reply = await studio.submit(.init(action:"wake",id:item.id)) { desk.select(job:reply.id) }
                    }
                }
            } message: { _ in Text("This starts an assignment with the configured model and permissions.") }
    }
}

struct ScheduleEditor: View {
    @Environment(Studio.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let initial: WakeSchedule
    @State private var item: WakeSchedule
    @State private var start: Date
    @State private var interval: Int
    @State private var customInterval: Bool
    @State private var trigger: String
    @State private var quietStart: String
    @State private var quietEnd: String
    @State private var parent: String
    @State private var confirm = false
    @State private var saving = false
    private let triggers = ["manual","time","message","context","complete","received","inbound","approval","failed","evidence","parent"]

    init(initial: WakeSchedule) {
        self.initial = initial
        _item = State(initialValue:initial)
        _trigger = State(initialValue:initial.parent == nil ? initial.trigger.nonempty ?? "time" : "parent")
        _parent = State(initialValue:initial.parent ?? "")
        _start = State(initialValue:initial.at.instant ?? Date.now.addingTimeInterval(3600))
        _interval = State(initialValue:initial.interval/60)
        _customInterval = State(initialValue:![0,60,1440,10080].contains(initial.interval/60))
        _quietStart = State(initialValue:initial.quietStart ?? "")
        _quietEnd = State(initialValue:initial.quietEnd ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Work") {
                    TextField("Schedule name",text:$item.name)
                    TextField("Assignment",text:$item.brief,axis:.vertical).lineLimit(3...7)
                    if item.linked { sourceInformation }
                    else {
                        TeamPicker(selected:$item.preset)
                        ModelPicker(selected:$item.model)
                        Picker("Room",selection:$item.room) {
                            Text("Create a room").tag("")
                            ForEach(studio.state.rooms) { Text($0.name).tag($0.id) }
                        }.onChange(of:item.room) { old,new in if !old.isEmpty && old != new { parent = "" } }
                        LabeledContent("Token budget") { TextField("0 for default",value:$item.budget,format:.number) }
                    }
                }
                Section("When") {
                    Picker("Run",selection:$trigger) {
                        ForEach(triggers,id:\.self) { Text(WakeSchedule.whenLabel($0)).tag($0) }
                    }
                    if trigger == "inbound" {
                        Text("This room’s incoming messages, including sandbox tests, can trigger work. Only arrival metadata enters the room.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if trigger == "parent" {
                        Picker("After schedule",selection:$parent) {
                            Text("Choose a schedule").tag("")
                            ForEach(studio.state.schedules.filter { $0.id != item.id && $0.room == item.room }) { Text($0.name).tag($0.id) }
                        }
                    }
                    if trigger == "time" { timeControls }
                    DisclosureGroup("Advanced") {
                        TextField("Time zone",text:$item.zone).rawInput()
                        TextField("Quiet from (HH:mm)",text:$quietStart).rawInput()
                        TextField("Quiet until (HH:mm)",text:$quietEnd).rawInput()
                    }
                    Toggle("Paused",isOn:$item.paused)
                }
                if item.linked && !item.matchesOriginal(in:studio.state) {
                    Text("The original work changed. Open its latest version before scheduling.")
                } else if draft.automatic {
                    Text("Agency can repeat this work while your office is running. You can pause it in Settings → Schedules and triggers.")
                } else if !item.paused {
                    Text("Start another run from Settings → Schedules and triggers whenever you’re ready.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle(item.linked ? "Keep doing this" : "Schedule work").inlineTitle()
            .toolbar {
                SheetTitle()
                ToolbarItem(placement:.confirmationAction) {
                    Button(draft.automatic ? "Review" : "Save") { confirm = true }.disabled(!valid)
                }
            }
            .confirmationDialog(draft.automatic ? "Allow this work to run automatically?" : "Save this schedule?",
                                isPresented:$confirm,titleVisibility:.visible) {
                Button(draft.automatic ? "Allow and save" : "Save schedule") { Task { await save() } }
            } message: { Text(confirmation) }
        }
    }
    private var sourceInformation: some View {
        Group {
            LabeledContent("Team",value:studio.state.preset(item.preset)?.name ?? item.preset)
            LabeledContent("Room",value:studio.state.room(item.room)?.name ?? item.room)
            LabeledContent("Model",value:studio.state.profile(item.model)?.name ?? item.model)
            if item.budget > 0 { LabeledContent("Budget per run",value:"\(item.budget) tokens") }
            Text("Future runs keep this assignment’s team, room, model and budget. You can edit the instructions above.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var timeControls: some View {
        Group {
            DatePicker("Start",selection:$start).environment(\.timeZone,TimeZone(identifier:item.zone) ?? .current)
            Picker("Repeat",selection:Binding(get:{ customInterval ? -1 : interval },set:{ next in
                customInterval = next == -1
                if customInterval { interval = max(1,interval) } else { interval = next }
            })) {
                Text("Once").tag(0)
                Text("Every hour").tag(60)
                Text("Every day").tag(1440)
                Text("Every week").tag(10080)
                Text("Custom").tag(-1)
            }
            if customInterval { LabeledContent("Every") { TextField("Minutes",value:$interval,format:.number); Text("minutes") } }
        }
    }
    private var draft: WakeSchedule {
        var proposed = item
        proposed.trigger = trigger == "time" || trigger == "parent" ? "" : trigger
        proposed.parent = trigger == "parent" ? parent : nil
        proposed.at = trigger == "time" ? start.ISO8601Format() : ""
        proposed.interval = trigger == "time" ? min(525600,max(0,interval))*60 : 0
        proposed.quietStart = quietStart.nonempty
        proposed.quietEnd = quietEnd.nonempty
        return proposed
    }
    private var confirmation: String {
        if item.paused { return "Work stays paused until you resume it." }
        if !draft.automatic { return "Only a manual request can start this work." }
        let model = studio.state.profile(item.model)
        var text = draft.timing + " · " + (model?.name.nonempty ?? item.model) + ". "
        if trigger == "time" { text += "Starts \(start.formatted(date:.abbreviated,time:.shortened)). " }
        text += model?.local == true && studio.state.localOnly ? "Uses your local office." : "Each run may use plan credits or incur provider charges."
        return text
    }
    private var valid: Bool {
        guard studio.owner, studio.canSubmit, !saving, !item.brief.trimmed.isEmpty, TimeZone(identifier:item.zone) != nil,
              item.budget >= 0, item.matchesOriginal(in:studio.state) else { return false }
        if trigger == "time" { return (0...525600).contains(interval) && (!customInterval || interval > 0) }
        if trigger == "parent" { return !parent.isEmpty && !item.room.isEmpty }
        return trigger == "manual" || !item.room.isEmpty
    }
    private func save() async {
        guard valid, let action = draft.saveAction(approved:true) else { return }
        saving = true
        defer { saving = false }
        if await studio.submit(action) != nil { dismiss() }
    }
}
