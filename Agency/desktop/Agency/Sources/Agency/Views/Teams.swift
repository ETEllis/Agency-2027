import SwiftUI
import UniformTypeIdentifiers

struct TeamPicker: View {
    @Environment(Studio.self) private var studio
    @Binding var selected: String
    var body: some View {
        Picker("Team",selection:$selected) {
            ForEach(studio.state.presets) { Text($0.name).tag($0.id) }
        }
    }
}

struct TeamIndex: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    @State private var making = false
    @State private var importing = false
    @State private var imported: Preset?
    @State private var query = ""
    private var visible: [Preset] {
        studio.state.presets.filter { query.isEmpty || ($0.name + " " + $0.summary).localizedStandardContains(query) }
    }
    var body: some View {
        NativePage {
            Text("Choose your team").font(.title.weight(.semibold))
            TextField("Search the roster",text:$query).textFieldStyle(.roundedBorder)
            LazyVStack(alignment:.leading,spacing:16) {
                ForEach(visible) { team in
                    HStack(alignment:.center,spacing:13) {
                        NavigationLink(value:Destination.team(team.id)) {
                            HStack(alignment:.top,spacing:13) {
                                Image(systemName:team.glyph).font(.title2).foregroundStyle(ink.relay).frame(width:32)
                                VStack(alignment:.leading,spacing:6) {
                                    Text(team.name).font(.headline)
                                    Text(team.summary).font(.subheadline).foregroundStyle(ink.muted)
                                    Text("\(team.people.count) people · \(team.edges.count) paths · v\(team.version)")
                                        .font(.caption).foregroundStyle(ink.gold)
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle()).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain)
                        Button("Use") {
                            if desk.selectedTeam != team.id { StudioFeedback.shared.signal(.select) }
                            desk.compose(team:team.id)
                        }.buttonStyle(.bordered).controlSize(.large)
                            .accessibilityLabel("Use \(team.name)")
                    }
                    Divider()
                }
                if visible.isEmpty { ContentUnavailableView.search(text:query) }
            }
        }.toolbar {
            if studio.owner {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        Button("Create from a brief",systemImage:"plus") { making = true }
                        Button("Import team",systemImage:"square.and.arrow.down") { importing = true }
                    } label:{ Label("New team",systemImage:"plus") }
                }
            }
        }
        .sheet(isPresented:$making) { MakeTeam().editorSheet() }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) { answer in
            do {
                let url = try answer.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size < 1024*1024 else {
                    throw StudioError.issue("Team files must be smaller than 1 MiB.")
                }
                let decoded = try JSONDecoder().decode(Preset.self,from:Data(contentsOf:url))
                imported = try decoded.asNewTeam()
            } catch { studio.show("Couldn’t import this team",error) }
        }
        .sheet(item:$imported) { team in TeamEditor(initial:team,copying:true).editorSheet() }
    }
}

extension Preset {
    /// External templates contribute topology and visible role descriptions only.
    /// Do not send imported credentials, tools, prompts, models or grants to a host.
    func asNewTeam() throws -> Preset {
        guard 1...40 ~= roles.count, roles.allSatisfy({ 1...8 ~= $0.partners.count }) else {
            throw StudioError.issue("A team needs 1–40 roles and 1–8 partners in each role.")
        }
        let safeRoles = roles.enumerated().map { i,role in
            let partners = role.partners.enumerated().map { n,member in
                Agent(id:"r\(i).p\(n)",name:member.name,role:role.name,mission:member.mission)
            }
            return OfficeRole(id:"r\(i)",name:role.name,partners:partners,x:role.x,y:role.y)
        }
        return Preset(name:name,summary:summary,access:["Current brief","Room artifacts"],version:1,
                      roles:safeRoles,edges:edges,kind:"custom",custom:true,trigger:"On request",output:"Reviewed work")
    }
}

struct MakeTeam: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var work = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Team name",text:$name)
                Section {
                    TextField("Describe the assignment or list responsibilities",text:$work,axis:.vertical).lineLimit(5...12)
                } header: { Text("What work should this team do?") } footer: {
                    Text("Use a sentence, or one role per line with its mission. You can change the team before assigning work.")
                }
            }.formStyle(.grouped).navigationTitle("Create team").inlineTitle().toolbar {
                SheetTitle()
                ToolbarItem(placement:.confirmationAction) {
                    Button("Create") {
                        Task {
                            guard let reply = await studio.submit(.init(action:"createTeam",text:work.trimmed,name:name.trimmed)) else { return }
                            dismiss()
                            desk.teamsPath = [.team(reply.id)]
                        }
                    }.disabled(!studio.canSubmit || work.trimmed.isEmpty)
                }
            }
        }
    }
}

struct TeamPage: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    let id: String
    @State private var role: String?
    @State private var copying = false
    @State private var editing = false
    @State private var exporting = false
    @State private var file = OfficeDocument(data:Data())
    private var team: Preset? { studio.state.preset(id) }
    var body: some View {
        if let team {
            NativePage {
                Text(team.name).font(.title.weight(.semibold))
                Text(team.summary)
                Text("Access · \(team.access.joined(separator:" · "))").foregroundStyle(ink.muted)
                HStack {
                    Button("Use this team") {
                        if desk.selectedTeam != id { StudioFeedback.shared.signal(.select) }
                        desk.compose(team:id)
                    }.buttonStyle(.borderedProminent)
                    if studio.owner {
                        Menu {
                            if team.custom { Button("Edit version \(team.version)") { copying = false;editing = true } }
                            Button("Duplicate") { copying = true;editing = true }
                            Button("Export sanitized team") { Task { await export(team) } }
                            if team.version > 1 {
                                Menu("Export earlier version") {
                                    ForEach((1..<team.version).reversed(),id:\.self) { v in
                                        Button("Version \(v)") { Task { await export(team,version:v) } }
                                    }
                                }
                            }
                        } label: { Label("Manage",systemImage:"ellipsis.circle") }
                    }
                }.controlSize(.large)
                TeamMap(trace:Trace(team,[]),event:nil,roleID:$role)
                Text("People").font(.title2)
                ForEach(team.people) { person in
                    NavigationLink(value:Destination.member(person.id)) {
                        HStack {
                            VStack(alignment:.leading,spacing:6) {
                                Text("\(person.role) · \(person.name)").font(.headline)
                                Text(person.mission).font(.subheadline).foregroundStyle(ink.muted)
                            }
                            Spacer()
                            Image(systemName:"chevron.right")
                        }.multilineTextAlignment(.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.navigationTitle("Team").inlineTitle()
                .sheet(isPresented:$editing) { TeamEditor(initial:team,copying:copying).editorSheet() }
                .fileExporter(isPresented:$exporting,document:file,contentType:.json,defaultFilename:team.name) {
                    if case .failure(let error) = $0 { studio.show("Export failed",error) }
                }
        } else { MissingItem(noun:"Team") }
    }
    private func export(_ team: Preset, version: Int? = nil) async {
        do {
            guard let api = studio.api else { return }
            let safe: Preset = try await api.fetch("teams/"+team.id,query:[URLQueryItem(name:"version",value:String(version ?? team.version))])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            file = OfficeDocument(data:try encoder.encode(safe))
            exporting = true
        } catch { studio.show("Couldn’t export this version",error) }
    }
}

struct TeamEditor: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @State private var team = Preset()
    @State private var routes = ""
    @State private var initialized = false
    @State private var invalid = false
    let initial: Preset
    let copying: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name",text:$team.name)
                    TextField("Outcome",text:$team.summary,axis:.vertical).lineLimit(1...4)
                } footer: {
                    Text("Save a fresh role definition. Tool grants, model overrides, prior conversations and credentials don’t transfer.")
                }
                ForEach($team.roles) { $role in
                    let n = (team.roles.firstIndex(where:{ $0.id == role.id }) ?? 0)+1
                    Section("Role \(n)") {
                        TextField("Name",text:$role.name)
                        ForEach($role.partners) { $person in
                            TextField("Partner",text:$person.name)
                            TextField("Mission",text:$person.mission,axis:.vertical).lineLimit(2...5)
                            if role.partners.count > 1 {
                                Button("Remove \(person.name)",role:.destructive) {
                                    role.partners.removeAll { $0.id == person.id }
                                }
                            }
                        }
                        if role.partners.count < 8 {
                            Button("Add partner") { role.partners.append(Agent(id:UUID().uuidString,role:role.name)) }
                        }
                        LabeledContent("Horizontal") { Slider(value:$role.x,in:0...1) }
                        LabeledContent("Vertical") { Slider(value:$role.y,in:0...1) }
                    }
                }
                Section("Team shape") {
                    Button("Add role",systemImage:"plus") {
                        team.roles.append(OfficeRole(id:UUID().uuidString, partners:[Agent(id:UUID().uuidString)], x:0.5,y:0.5))
                    }.disabled(team.roles.count>=40)
                    Button("Remove last role",role:.destructive) {
                        team.roles.removeLast()
                    }.disabled(team.roles.count<2)
                    TextField("Paths",text:$routes,axis:.vertical).lineLimit(2...8).rawInput()
                    Text("Each path connects two role numbers. Separate paths with commas, for example 1-2, 2-3.").font(.footnote)
                }
            }.formStyle(.grouped).navigationTitle(copying ? "Review new team" : "Edit team").inlineTitle()
                .toolbar {
                    SheetTitle()
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Save") { Task { await save() } }.disabled(team.name.trimmed.isEmpty || !studio.canSubmit)
                    }
                }
                .alert("Check role paths",isPresented:$invalid) {
                    Button("OK") {}
                } message:{ Text("Each pair needs two different, existing role numbers.") }
        }.onAppear {
            guard !initialized else { return }
            initialized = true
            team = initial
            if copying {
                if !initial.id.isEmpty { team.name += " copy" }
                team.id = ""
                team.version = 1
            }
            routes = initial.edges.map { $0.map(String.init).joined(separator:"-") }.joined(separator:", ")
        }
    }

    private func save() async {
        var edges: [[Int]] = []
        for line in routes.split(separator:",") {
            let values = line.split(separator:"-",omittingEmptySubsequences:false)
            guard values.count == 2,let a = Int(String(values[0]).trimmed),let b = Int(String(values[1]).trimmed),
                  (1...team.roles.count).contains(a), (1...team.roles.count).contains(b), a != b else { invalid = true;return }
            edges.append([a,b])
        }
        team.edges = edges
        guard var safe = try? team.asNewTeam() else { invalid = true; return }
        safe.id = team.id
        safe.version = team.version
        guard let reply = await studio.submit(.init(action:"preset",definition:safe)) else { return }
        dismiss()
        desk.teamsPath = [.team(reply.id)]
    }
}

struct MemberPage: View {
    @Environment(Studio.self) private var studio
    let id: String
    @State private var editing = false
    private var related: [RunEvent] { studio.state.events.filter { $0.actor == id || $0.target == id } }
    var body: some View {
        if let person = studio.state.agent(id) {
            NativePage {
                Text(person.role).commandLabel()
                Text(person.name).font(.title.weight(.semibold))
                Text(person.mission).font(.title3)
                if studio.owner {
                    Button("Edit future assignments",systemImage:"slider.horizontal.3") { editing = true }
                        .buttonStyle(.bordered)
                }
                Group {
                    LabeledContent("Model",value:studio.state.profile(person.model)?.name ?? "Inherit")
                    LabeledContent("Reasoning",value:person.effort)
                    LabeledContent("Voice",value:person.voice.nonempty ?? "Inherit")
                    LabeledContent("Memory",value:person.memory)
                    LabeledContent("Tools",value:person.tools.joined(separator:", ").nonempty ?? "None")
                    LabeledContent("Data",value:person.data.joined(separator:", ").nonempty ?? "None")
                    LabeledContent("Skills",value:person.skills.joined(separator:", ").nonempty ?? "None")
                    LabeledContent("MCP",value:person.mcp.joined(separator:", ").nonempty ?? "None")
                    LabeledContent("Plugins",value:person.plugins.joined(separator:", ").nonempty ?? "None")
                }
                DisclosureGroup("System instructions") { Text(person.prompt).textSelection(.enabled) }
                Text("Assignments and evidence").font(.title2)
                let tokens = related.compactMap(\.tokens).reduce(0,+)
                let prices = related.compactMap(\.cost)
                if tokens > 0 { Text("\(tokens) recorded tokens") }
                if !prices.isEmpty { Text("Recorded cost · \(prices.reduce(0,+),format:.currency(code:"USD"))") }
                ForEach(related.reversed().prefix(35)) { EventRow(event:$0) }
            }.navigationTitle("Teammate").inlineTitle()
                .sheet(isPresented:$editing) { MemberEditor(initial:person).editorSheet() }
        } else { MissingItem(noun:"Teammate") }
    }
}

struct MemberEditor: View {
    @Environment(Studio.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let initial: Agent
    @State private var person = Agent()
    @State private var confirming = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Responsibility") {
                    TextField("Mission",text:$person.mission,axis:.vertical).lineLimit(2...7)
                    TextField("System instructions",text:$person.prompt,axis:.vertical).lineLimit(4...12)
                }
                Section("Routing") {
                    ModelPicker(selected:$person.model,inherit:true)
                    EffortPicker(effort:$person.effort,inherit:true,
                                 connection:studio.state.profile(person.model.nonempty ?? studio.preferredModel))
                    TextField("Voice ID",text:$person.voice).rawInput()
                    Picker("Remember",selection:$person.memory) {
                        ForEach(["none","job","room","project","office"],id:\.self) { Text($0.capitalized).tag($0) }
                    }
                }
                Section {
                    ForEach(initial.tools,id:\.self) { tool in
                        Toggle(tool.capitalized,isOn:Binding(get:{person.tools.contains(tool)},set:{ on in
                            if on && !person.tools.contains(tool) { person.tools.append(tool) }
                            else if !on { person.tools.removeAll { $0 == tool } }
                        }))
                    }
                } header:{ Text("Tools") } footer:{ Text("Access can only be reduced. Restoring a grant requires a new role.") }
            }.formStyle(.grouped).navigationTitle(initial.name).inlineTitle()
                .toolbar {
                    SheetTitle()
                    ToolbarItem(placement:.confirmationAction) { Button("Save") { confirming = true }.disabled(!studio.canSubmit) }
                }
                .confirmationDialog("Change future assignments?",isPresented:$confirming) {
                    Button("Save changes") {
                        Task { if await studio.submit(.init(action:"agent",agent:person)) != nil { dismiss() } }
                    }
                } message: { Text("All presets that share this identity will use these settings. Removed tools cannot be added back here.") }
        }.onAppear { person = initial }
    }
}
