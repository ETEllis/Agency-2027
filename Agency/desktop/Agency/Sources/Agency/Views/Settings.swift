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

    @ViewBuilder private var windowSettings: some View {
        let choices = Picker("Window", selection: $window.withCue(.mode)) {
            ForEach(OfficeWindow.allCases) { view in
                Label(view.name, systemImage: view.symbol).tag(view)
            }
        }
        if typeSize.isAccessibilitySize { choices.pickerStyle(.menu) }
        else { choices.pickerStyle(.segmented) }
    }

    var body: some View {
        Form {
            Section {
                Button {
                    desk.showSetup = true
                } label: {
                    Label(studio.owner ? "Set up models and voice" : "Set up this device",systemImage:"slider.horizontal.3")
                }
            }
            Section {
                LabeledContent("Office",value:studio.state.host)
                LabeledContent("Device",value:studio.device.name)
                LabeledContent("Access",value:studio.owner ? "Owner" : "Selected rooms")
                LabeledContent("Endpoint") { Text(studio.address).textSelection(.enabled) }
                if let key = studio.api?.identity.fingerprint, !key.isEmpty {
                    LabeledContent("Certificate") { Text(key).font(.caption.monospaced()).textSelection(.enabled) }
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
                NavigationLink(value:Destination.hosting) { Label("Host options",systemImage:"server.rack") }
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
                    LabeledContent("Provider",value:model.provider)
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
                            Button("Discover") { begin(model,testing:false) }
                            Button("Edit") { editing = model }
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
    private let catalog = ["ollama","lmstudio","mlx","codex","openai","responses","anthropic","gemini","openrouter","compatible"]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Display name",text:$model.name)
                    Picker("Provider",selection:$model.provider) {
                        ForEach(catalog,id:\.self) { Text($0 == "codex" ? "ChatGPT via Codex" : $0).tag($0) }
                    }.onChange(of:model.provider) { old,new in
                        if !old.isEmpty && old != new { model.baseURL = ""; key = ""; model.effort = "auto" }
                    }
                    TextField("Model ID",text:Binding(get:{model.model},set:{ next in
                        model.model = next
                        model.effort = "auto"
                    })).rawInput()
                    if model.provider == "codex" {
                        Text("Choose Set up a connection to sign in with ChatGPT and see the models available to this office.").font(.footnote)
                    } else {
                        TextField("Base URL or provider default",text:Binding(get:{model.baseURL},set:{ next in
                            model.baseURL = next
                            model.effort = "auto"
                            key = ""
                        })).rawInput()
                        SecureField("New API key if required",text:$key).rawInput()
                        Text("Check the endpoint before entering a key. The host saves it outside the public configuration.").font(.footnote)
                    }
                }
                DisclosureGroup("Advanced") {
                    EffortPicker(effort:$model.effort,connection:model,secret:key)
                    Toggle("Tools available",isOn:$model.tools)
                    Stepper("Parallel requests · \(model.concurrency)",value:$model.concurrency,in:1...32)
                    LabeledContent("Context") { TextField("Tokens",value:$model.context,format:.number) }
                    LabeledContent("Input price") { TextField("Input",value:$model.inputPrice,format:.number) }
                    LabeledContent("Output price") { TextField("Output",value:$model.outputPrice,format:.number) }
                }
            }.formStyle(.grouped).navigationTitle("Model profile").inlineTitle()
                .onAppear { model = original }
                .toolbar {
                    SheetTitle()
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Save") { confirm = true }.disabled(!studio.canSubmit || model.model.trimmed.isEmpty || model.name.trimmed.isEmpty)
                    }
                }
                .confirmationDialog("Save this model connection?",isPresented:$confirm) {
                    Button("Save profile") {
                        Task {
                            let reply = await studio.submit(.init(action:"profile",profile:model,key:key.nonempty))
                            key = ""
                            if reply != nil { dismiss() }
                        }
                    }
                } message: { Text("Jobs using a changed profile may pause until you review them.") }
        }
    }
}

struct SchedulePage: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @State private var selected: WakeSchedule?
    @State private var waking: WakeSchedule?
    var body: some View {
        Form {
            if studio.owner {
                Button("Schedule work",systemImage:"plus") {
                    selected = WakeSchedule(preset:"director",zone:TimeZone.current.identifier,model:"local")
                }
            }
            if studio.state.schedules.isEmpty { Text("No scheduled work yet.") }
            ForEach(studio.state.schedules) { wake in
                Section(wake.name) {
                    Text(wake.brief)
                    LabeledContent("Trigger",value:wake.parent == nil ? (wake.trigger.nonempty ?? "Time") : "After parent run")
                    if !wake.at.isEmpty { LabeledContent("Next",value:wake.at) }
                    if wake.interval > 0 { LabeledContent("Interval",value:"\(wake.interval/60) minutes") }
                    if let last = wake.last { LabeledContent("Last wake",value:last) }
                    LabeledContent("Zone",value:wake.zone)
                    if studio.owner {
                        HStack {
                            Button(wake.paused ? "Resume" : "Pause") {
                                Task { await studio.submit(.init(action:"toggleSchedule",id:wake.id)) }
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
    @State private var item = WakeSchedule()
    @State private var start = Date.now.addingTimeInterval(3600)
    @State private var interval = 0
    @State private var trigger = "time"
    @State private var quietStart = ""
    @State private var quietEnd = ""
    @State private var parent = ""
    @State private var confirm = false
    private let triggers = ["time","message","received","inbound","context","approval","complete","failed","evidence","manual","parent"]
    var body: some View {
        NavigationStack {
            Form {
                Section("Work") {
                    TextField("Schedule name",text:$item.name)
                    TextField("Assignment",text:$item.brief,axis:.vertical).lineLimit(3...7)
                    TeamPicker(selected:$item.preset)
                    ModelPicker(selected:$item.model)
                    Picker("Room",selection:$item.room) {
                        Text("New project each run").tag("")
                        ForEach(studio.state.rooms) { Text($0.name).tag($0.id) }
                    }.onChange(of:item.room) { old,new in if !old.isEmpty && old != new { parent = "" } }
                    LabeledContent("Token budget") { TextField("0 for default",value:$item.budget,format:.number) }
                }
                Section("When") {
                    Picker("Trigger",selection:$trigger) {
                        ForEach(triggers,id:\.self) { Text($0.capitalized).tag($0) }
                    }
                    if trigger == "parent" {
                        Picker("After schedule",selection:$parent) {
                            Text("Choose a schedule").tag("")
                            ForEach(studio.state.schedules.filter { $0.id != item.id && $0.room == item.room }) { Text($0.name).tag($0.id) }
                        }
                    }
                    if trigger == "time" {
                        DatePicker("Start",selection:$start).environment(\.timeZone,TimeZone(identifier:item.zone) ?? .current)
                        LabeledContent("Repeat in minutes") { TextField("0 for once",value:$interval,format:.number) }
                    }
                    TextField("IANA time zone",text:$item.zone).rawInput()
                    TextField("Quiet from (HH:mm)",text:$quietStart).rawInput()
                    TextField("Quiet until (HH:mm)",text:$quietEnd).rawInput()
                    Toggle("Paused",isOn:$item.paused)
                }
            }.formStyle(.grouped).navigationTitle("Schedule work").inlineTitle()
                .onAppear {
                    item = initial
                    trigger = initial.parent == nil ? (initial.trigger.nonempty ?? "time") : "parent"
                    parent = initial.parent ?? ""
                    if let date = item.at.instant { start = date }
                    interval = initial.interval/60
                    quietStart = initial.quietStart ?? "";quietEnd = initial.quietEnd ?? ""
                }
                .toolbar {
                    SheetTitle()
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Save") { confirm = true }.disabled(!valid)
                    }
                }
                .confirmationDialog("Save this schedule?",isPresented:$confirm) {
                    Button("Save schedule") { Task { await save() } }
                } message: { Text("Future wakes may invoke the selected profiles. Hosted calls can incur charges.") }
        }
    }
    private var valid: Bool {
        guard studio.canSubmit, !item.brief.trimmed.isEmpty, TimeZone(identifier:item.zone) != nil,
              (0...525600).contains(interval),item.budget >= 0 else { return false }
        if trigger == "parent" { return !parent.isEmpty && !item.room.isEmpty }
        return trigger == "time" || trigger == "manual" || !item.room.isEmpty
    }
    private func save() async {
        item.trigger = trigger == "time" || trigger == "parent" ? "" : trigger
        item.parent = trigger == "parent" ? parent : nil
        item.at = trigger == "time" ? start.ISO8601Format() : ""
        item.interval = trigger == "time" ? interval*60 : 0
        item.quietStart = quietStart.nonempty
        item.quietEnd = quietEnd.nonempty
        if await studio.submit(.init(action:"schedule",schedule:item)) != nil { dismiss() }
    }
}
