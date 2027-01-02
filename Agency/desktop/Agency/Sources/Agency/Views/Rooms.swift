import SwiftUI

struct DecisionQueue: View {
    @Environment(Studio.self) private var studio
    var body: some View {
        NativePage {
            Text("What needs your say?").font(.title.weight(.semibold))
            if studio.state.pending.isEmpty {
                ContentUnavailableView("All caught up",systemImage:"checkmark.shield",
                    description:Text("Decisions appear here when a team needs your permission."))
            }
            ForEach(studio.state.pending) { DecisionCard(item:$0) }
            let past = studio.state.decisions.filter { $0.status != "pending" }
            if !past.isEmpty {
                Text("Past decisions").font(.title2)
                ForEach(past.reversed()) { item in
                    NavigationLink(value:Destination.run(item.job)) {
                        VStack(alignment:.leading,spacing:6) {
                            StatusWord(word:item.status)
                            Text(item.title)
                            Text([item.by,item.created].compactMap { $0 }.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }
}

struct DecisionCard: View {
    let item: Decision
    var showJob = true
    @Environment(Studio.self) private var studio
    @Environment(\.studioInk) private var ink
    @State private var note = ""
    @State private var confirm = false
    @State private var allow = false
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Needs your decision",systemImage:"hand.raised").commandLabel().foregroundStyle(ink.gold)
            Text(item.title).font(.title3.weight(.semibold))
            if let job = studio.state.job(item.job), showJob {
                NavigationLink(job.label,value:Destination.run(job.id))
            }
            Text(item.detail).textSelection(.enabled)
            if !item.before.isEmpty || !item.after.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    if !item.before.isEmpty {
                        Label("Before",systemImage:"minus.circle").foregroundStyle(ink.warning)
                        Text(item.before).textSelection(.enabled)
                    }
                    if !item.after.isEmpty {
                        Label("Proposed",systemImage:"plus.circle").foregroundStyle(ink.verified)
                        Text(item.after).textSelection(.enabled)
                    }
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
                    .background(ink.wash,in:.rect(cornerRadius:12))
            }
            if let cause = item.cause, studio.state.events.contains(where:{ $0.id == cause }) {
                NavigationLink("Inspect evidence",value:Destination.event(cause))
            }
            if studio.owner {
            TextField("Leave a note for the team",text:$note,axis:.vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
            HStack {
                Button("Decline") { allow = false; confirm = true }.buttonStyle(.bordered)
                Button("Approve") { allow = true; confirm = true }.buttonStyle(.borderedProminent)
            }.disabled(!studio.canSubmit).controlSize(.large)
            } else { Text("An office owner must decide.").foregroundStyle(ink.muted) }
        }.padding(18).background(ink.layer,in:.rect(cornerRadius:18))
        .confirmationDialog(allow ? "Approve this change?" : "Decline this change?",isPresented:$confirm) {
            Button(allow ? "Approve" : "Decline") {
                let choice = OfficeAction(action:"decide",id:item.id,text:note.nonempty,approve:allow)
                Task { await studio.submit(choice) }
            }
        } message: { Text(item.title + " This records your decision in the office ledger.") }
    }
}

struct RoomIndex: View {
    @Environment(Studio.self) private var studio
    @State private var search = ""
    @State private var creating = false
    private var rooms: [Room] { studio.state.rooms.reversed().filter { search.trimmed.isEmpty || $0.name.localizedStandardContains(search) } }
    var body: some View {
        NativePage {
            Text("Rooms").font(.title.weight(.semibold))
            TextField("Find a room",text:$search).textFieldStyle(.roundedBorder)
            if rooms.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No rooms yet" : "No matching rooms",systemImage:"bubble.left.and.bubble.right")
            }
            LazyVStack(spacing:12) {
                ForEach(rooms) { room in
                    NavigationLink(value:Destination.room(room.id)) {
                        HStack(spacing:14) {
                            Image(systemName:room.kind == "private" ? "lock" : "person.2").foregroundStyle(.secondary)
                            VStack(alignment:.leading,spacing:6) {
                                Text(room.name).font(.headline)
                                Text(room.kind.capitalized + " · " + String(room.members.count) + " participants").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"chevron.right")
                        }.padding(.vertical,8).contentShape(Rectangle()).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .toolbar {
            ToolbarItem(placement:.primaryAction) {
                Button("New room",systemImage:"plus") { creating = true }.disabled(!studio.owner)
            }
        }.sheet(isPresented:$creating) { CreateRoom().editorSheet() }
    }
}

struct CreateRoom: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @State private var name = ""
    @State private var kind = "private"
    @State private var team = "director"
    var body: some View {
        NavigationStack {
            Form {
                TextField("Room name",text:$name)
                Picker("Type",selection:$kind) {
                    ForEach(["private","project","office","shared"],id:\.self) { Text($0.capitalized).tag($0) }
                }
                TeamPicker(selected:$team)
                Text("The room starts with its owner. Invite specialists or give another device access in Settings.")
                    .foregroundStyle(.secondary)
            }.formStyle(.grouped).navigationTitle("New room").inlineTitle()
            .toolbar {
                SheetTitle()
                ToolbarItem(placement:.confirmationAction) {
                    Button("Create") {
                        Task {
                            guard let reply = await studio.submit(.init(action:"room",preset:team,kind:kind,name:name.trimmed)) else {return}
                            dismiss()
                            desk.open(room:reply.id)
                        }
                    }.disabled(!studio.canSubmit || name.trimmed.isEmpty)
                }
            }
        }
    }
}

struct RoomPage: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    let id: String
    @State private var message = ""
    @State private var target = ""
    @State private var transfer = false
    @State private var team = ""
    @State private var schedule = false
    @State private var showingPeople = false
    @State private var confirmDelegate = false
    private var room: Room? { studio.state.room(id) }
    private var involved: [Agent] { studio.state.participants.filter { room?.members.contains($0.id) == true } }
    private var log: [RunEvent] {
        studio.state.events.filter { $0.room == id && ["message","received","handoff","invite","leave","inbound","voice"].contains($0.kind) }
    }
    private var assignments: [Job] { studio.state.latest.filter { $0.room == id } }

    var body: some View {
        if let room {
            NativePage {
                HStack {
                    Text(room.kind.capitalized + " · " + String(room.members.count) + " participants")
                        .commandLabel().foregroundStyle(ink.gold)
                    Spacer()
                    Button("People",systemImage:"person.2") { showingPeople = true }
                }
                if !assignments.isEmpty {
                    DisclosureGroup("Assignments · \(assignments.count)") {
                        ForEach(assignments) { RunLink(job:$0) }
                    }
                }
                if log.isEmpty {
                    Text("Write to the room, hand a brief to a team, or direct a message to a specialist.").foregroundStyle(ink.muted)
                }
                LazyVStack(alignment:.leading,spacing:10) {
                    ForEach(log) { item in
                        VStack(alignment:.leading,spacing:7) {
                            HStack {
                                Text(studio.state.route(item)).font(.subheadline.weight(.semibold)).foregroundStyle(ink.relay)
                                Spacer()
                                Text(item.at.shortTime).font(.caption.monospacedDigit()).foregroundStyle(ink.muted)
                            }
                            if item.kind != "message" { StatusWord(word:item.kind) }
                            Text(item.text).textSelection(.enabled)
                        }.padding(14).background(ink.layer,in:.rect(cornerRadius:15))
                        .contextMenu {
                            Button("Use as brief") { message = item.text;target = "@team" }
                            Button("Review handoff") { message = item.text;transfer = true }
                        }
                    }
                }
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Picker("Send to",selection:$target) {
                            Text("Room message").tag("")
                            Text("Assign team").tag("@team")
                            ForEach(involved) { Text("\($0.role) · \($0.name)").tag($0.id) }
                        }.labelsHidden().pickerStyle(.menu)
                        if target == "@team" { TeamPicker(selected:$team).labelsHidden() }
                        Spacer()
                        DirectorPhoneKey(context: TalkContext(room: id), diameter: 44)
                    }
                    HStack {
                        TextField("Message or brief",text:$message,axis:.vertical).lineLimit(1...6)
                            .textFieldStyle(.roundedBorder)
                        Button(target.isEmpty ? "Send" : "Assign") {
                            if !target.isEmpty && !studio.state.localOnly { confirmDelegate = true }
                            else { dispatch() }
                        }.buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command)
                            .disabled(!studio.canSubmit || message.trimmed.isEmpty)
                    }
                }.padding(.horizontal,18).padding(.vertical,12).background(.regularMaterial)
            }
            .navigationTitle(room.name).inlineTitle()
            .toolbar {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        Button("Share selected text with another room",systemImage:"arrow.right") { transfer = true }
                        Button("Schedule an assignment",systemImage:"alarm") { schedule = true }.disabled(!studio.owner)
                    } label:{ Label("Room actions",systemImage:"ellipsis.circle") }
                }
            }
            .onAppear { if team.isEmpty { team = room.preset } }
            .sheet(isPresented:$showingPeople) { RoomPeople(id:id).editorSheet() }
            .sheet(isPresented:$transfer) { HandoffSheet(room:room,initial:message).editorSheet() }
            .sheet(isPresented:$schedule) {
                ScheduleEditor(initial:WakeSchedule(preset:team,room:id,brief:message,zone:TimeZone.current.identifier,model:studio.preferredModel)).editorSheet()
            }
            .confirmationDialog("Send this assignment?",isPresented:$confirmDelegate) {
                Button("Assign") { dispatch() }
            } message: { Text("Hosted profiles are enabled. Any assigned hosted models may incur provider charges.") }
        } else { MissingItem(noun:"Room") }
    }

    private func dispatch() {
        let body = message
        let sendTo = target
        let action = sendTo == "@team" ? OfficeAction(action:"run",room:id,preset:team,brief:body.trimmed)
            : OfficeAction(action:"message",room:id,text:body.trimmed,target:sendTo.nonempty)
        Task {
            guard let response = await studio.submit(action) else { return }
            if body == message { message = "" }
            if !sendTo.isEmpty { desk.select(job:response.id) }
        }
    }
}

struct RoomPeople: View {
    @Environment(Studio.self) private var studio
    let id: String
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                if let room = studio.state.room(id) {
                    Text("Inviting a specialist does not copy your other rooms or grant new tools.")
                        .foregroundStyle(.secondary)
                    ForEach(studio.state.participants.filter { query.trimmed.isEmpty || ($0.name + " " + $0.role).localizedStandardContains(query) }) { person in
                        let joined = room.members.contains(person.id)
                        HStack {
                            VStack(alignment:.leading) {
                                Text(person.name).font(.headline)
                                Text(person.role).font(.subheadline)
                            }
                            Spacer()
                            Button(joined ? "Remove" : "Invite") {
                                Task { await studio.submit(.init(action:joined ? "leave" : "invite",room:id,actor:person.id)) }
                            }.buttonStyle(.bordered).disabled(!studio.canSubmit || !studio.owner)
                        }
                    }
                }
            }.searchable(text:$query).navigationTitle("Room access").inlineTitle().toolbar { SheetTitle() }
        }
    }
}

struct HandoffSheet: View {
    @Environment(Studio.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let room: Room
    let initial: String
    @State private var target = ""
    @State private var text = ""
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            Form {
                Picker("Destination",selection:$target) {
                    Text("Choose a room").tag("")
                    ForEach(studio.state.rooms.filter { $0.id != room.id }) { Text($0.name).tag($0.id) }
                }
                Section("Only this text will cross rooms") {
                    TextField("Write out the exact handoff",text:$text,axis:.vertical).lineLimit(5...16)
                    Text("No conversation history, credentials, permissions or files are attached. Review this text before sending.").font(.footnote)
                }
            }.formStyle(.grouped).navigationTitle("Handoff").inlineTitle()
                .onAppear { text = initial }
                .toolbar {
                    SheetTitle()
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Share") { confirm = true }.disabled(!studio.canSubmit || target.isEmpty || text.trimmed.isEmpty)
                    }
                }
                .confirmationDialog("Share with \(studio.state.room(target)?.name ?? "another room")?",isPresented:$confirm) {
                    Button("Share text") {
                        Task {
                            if await studio.submit(.init(action:"handoff",room:room.id,text:text,target:target)) != nil { dismiss() }
                        }
                    }
                } message:{ Text(text) }
        }
    }
}
