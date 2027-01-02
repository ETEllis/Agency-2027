import Foundation
import Observation
import SwiftUI

enum ContactChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case email, sms, call
    var id: String { rawValue }
    var name: String {
        switch self {
        case .email: "Email"
        case .sms: "Text message"
        case .call: "Phone call"
        }
    }
    var icon: String {
        switch self {
        case .email: "envelope"
        case .sms: "message"
        case .call: "phone"
        }
    }
    var placeholder: String { self == .email ? "name@example.com" : "+1 202 555 0100" }
    var provider: String { self == .email ? "Resend" : "Twilio" }
    func address(_ input: String) -> String? {
        let value = input.trimmed
        guard !value.isEmpty, value.utf8.count <= 254, !value.contains(where:{ $0.isNewline || $0 == "\0" }) else { return nil }
        if self == .email {
            let pair = value.split(separator:"@",omittingEmptySubsequences:false)
            guard pair.count == 2, !pair[0].isEmpty, pair[1].contains("."), !pair[1].hasPrefix("."),
                  !pair[1].hasSuffix("."), !value.contains(where:{ $0.isWhitespace || "<>,;'".contains($0) }) else { return nil }
            return String(pair[0]) + "@" + pair[1].lowercased()
        }
        let number = value.filter { !" ()-".contains($0) }
        guard number.first == "+", (9...16).contains(number.utf8.count), !number.hasPrefix("+0"),
              number.utf8.dropFirst().allSatisfy({ (48...57).contains($0) }) else { return nil }
        return number
    }
    func accepts(subject: String, text: String, live: Bool) -> Bool {
        guard !text.trimmed.isEmpty, !text.contains("\0"), text.utf8.count <= 65_536,
              !subject.contains(where:{ $0.isNewline || $0 == "\0" }), subject.utf8.count <= 300 else { return false }
        switch self {
        case .email: return !live || !subject.trimmed.isEmpty
        case .sms: return text.unicodeScalars.count <= 1600
        case .call: return text.utf8.count <= 600
        }
    }
}

struct ContactSnapshot: Decodable, Sendable {
    struct Address: Decodable, Identifiable, Sendable, Equatable {
        let id, name, room, actor: String
        let channel: ContactChannel
        let address: String
        let shared: Bool
        var label: String { name + " · " + channel.name + " · " + address }
    }
    struct Grant: Decodable, Identifiable, Sendable, Equatable {
        let id, identity, actor, recipient: String
        let remaining: Int
        let revoked, sandbox: Bool
        var active: Bool { !revoked && remaining != 0 }
        var scope: String {
            if revoked { return "Revoked" }
            switch remaining {
            case 0: return "Used"
            case -1: return "Until revoked"
            default: return "One message"
            }
        }
    }
    struct Message: Decodable, Identifiable, Sendable, Equatable {
        let id, identity, room, actor: String
        let channel: ContactChannel
        let direction, from, to, subject, text, status, created, grant: String
        let sandbox: Bool
        let providerId, replyTo: String
        var inbound: Bool { direction == "inbound" }
        var recipient: String { inbound ? from : to }
        var summary: String { subject.nonempty ?? text.subject }
        var label: String {
            switch status {
            case "pending": "Needs review"
            case "approved": "Approved · unsent"
            case "denied": "Declined"
            case "sending": "Sending"
            case "sandbox": "Test recorded"
            case "accepted": "Accepted by provider"
            case "uncertain": "Check provider receipt"
            case "failed": "Failed"
            case "received": "Received"
            default: "Check status"
            }
        }
    }
    struct Event: Decodable, Identifiable, Sendable {
        let id, room, actor, kind, text, channel, at: String
    }
    struct Provider: Decodable, Sendable { let id: String; let configured: Bool }
    let live, localOnly, voiceCapture: Bool
    let publicOrigin: String
    let rate: Int
    let providers: [Provider]
    let identities: [Address]
    let grants: [Grant]
    let messages: [Message]
    let audit: [Event]

    var blocked: Bool { live && localOnly }
    var mode: String { blocked ? "Live delivery blocked" : live ? "Live delivery" : "Sandbox" }
    func identity(_ id: String) -> Address? { identities.first { $0.id == id } }
    func message(_ id: String) -> Message? { messages.first { $0.id == id } }
    func configured(_ id: String) -> Bool { providers.contains { $0.id == id && $0.configured } }
    func availableGrants(replyingTo reply: Message? = nil) -> [Grant] {
        guard !blocked else { return [] }
        return grants.filter { grant in
            guard grant.active, grant.sandbox != live, let address = identity(grant.identity),
                  address.shared || grant.actor == address.actor else { return false }
            guard let reply else { return true }
            return reply.inbound && reply.identity == grant.identity && reply.sandbox == grant.sandbox
                && reply.from == grant.recipient && reply.channel == address.channel && reply.to == address.address
        }
    }
    func canReview(_ item: Message) -> Bool {
        guard message(item.id) == item, item.direction == "outbound", !blocked, item.sandbox != live,
              let origin = identity(item.identity), origin.address == item.from, origin.channel == item.channel,
              origin.room == item.room else { return false }
        return availableGrants().contains {
            $0.id == item.grant && $0.identity == item.identity && $0.recipient == item.to && $0.actor == item.actor
        }
    }
    func canSend(_ item: Message) -> Bool {
        guard item.status == "approved", canReview(item) else { return false }
        if item.sandbox { return true }
        return item.channel == .email ? configured("resend") : configured("twilio") && configured("twilioSid")
    }
}

/// All contact actions use the dedicated owner endpoint. Message bodies and
/// recipients never pass through an assignment, agent prompt or model API.
struct ContactCommand: Encodable, Sendable {
    let action: String
    var id, name, room, actor: String?
    var channel: ContactChannel?
    var address, identity, grant, recipient, subject, text, replyTo, from: String?
    var provider, key, publicOrigin: String?
    var live, voiceCapture, shared, durable, confirm, approve: Bool?
    var rate: Int?

    static func settings(live: Bool, voiceCapture: Bool, origin: String, rate: Int) -> Self? {
        let base = origin.trimmed.hasSuffix("/") ? String(origin.trimmed.dropLast()) : origin.trimmed
        guard (1...60).contains(rate), !voiceCapture || live && !base.isEmpty else { return nil }
        if !base.isEmpty {
            guard let url = URLComponents(string:base), url.scheme == "https", let host = url.host,
                  !host.isEmpty, url.user == nil, url.password == nil, url.port == nil,
                  url.path.isEmpty, url.query == nil, url.fragment == nil, base == "https://" + host else { return nil }
        }
        return Self(action:"configure",publicOrigin:base,live:live,voiceCapture:voiceCapture,rate:rate)
    }
    static func draft(in snapshot: ContactSnapshot, grant: String, reply: ContactSnapshot.Message?,
                      subject: String, text: String) -> Self? {
        guard let selection = snapshot.availableGrants(replyingTo:reply).first(where:{ $0.id == grant }),
              let address = snapshot.identity(selection.identity),
              address.channel.accepts(subject:subject,text:text,live:snapshot.live) else { return nil }
        return Self(action:"draft",grant:selection.id,subject:address.channel == .email ? subject : nil,
                    text:text,replyTo:reply?.id)
    }
}

extension StudioAPI {
    func contacts() async throws -> ContactSnapshot { try await fetch("contact/state") }
    func contactRequest(_ action: ContactCommand, requestID: UUID) throws -> URLRequest {
        var call = try request("contact/action",body:JSONEncoder().encode(action))
        let id = action.action == "send" ? "send-" + (action.id ?? "") : requestID.uuidString
        call.setValue(id,forHTTPHeaderField:"Idempotency-Key")
        return call
    }
    func contact(_ action: ContactCommand, requestID: UUID = UUID()) async throws -> String {
        struct Receipt: Decodable { let id: String }
        let response = try await data(contactRequest(action,requestID:requestID))
        return try JSONDecoder().decode(Receipt.self,from:response.0).id
    }
}

@MainActor @Observable
final class ContactStore {
    let studio: Studio
    private let zone: UUID
    private(set) var snapshot: ContactSnapshot?
    private(set) var busy = false
    private(set) var loading = false
    private(set) var notice: String?
    private(set) var issue: String?
    @ObservationIgnored private var generation = UUID()
    init(studio: Studio) {
        self.studio = studio
        zone = studio.zone
    }
    var current: Bool { studio.zone == zone && studio.owner && studio.paired }
    var writable: Bool { current && studio.online && !busy }
    var rooms: [Room] { studio.state.rooms.filter { !members($0.id).isEmpty } }
    func members(_ id: String) -> [Agent] {
        guard let room = studio.state.room(id) else { return [] }
        return studio.state.participants.filter { room.members.contains($0.id) }
    }
    func room(_ id: String) -> String { studio.state.room(id)?.name ?? "Unavailable room" }
    func person(_ id: String) -> String { studio.state.participant(id) }
    func clearFeedback() { issue = nil; notice = nil }

    func refresh() async {
        guard current, !busy, let api = studio.api else { return }
        let ticket = UUID()
        generation = ticket
        loading = true
        defer { if generation == ticket { loading = false } }
        do {
            let update = try await api.contacts()
            guard current, generation == ticket, !Task.isCancelled else { return }
            snapshot = update
        } catch {
            if current, generation == ticket, !Task.isCancelled { issue = "Couldn’t load your messages. Check the office connection and refresh." }
        }
    }

    /// Check the exact message and current grant immediately before dispatch.
    /// A provider timeout always leads to review. There is no retry loop.
    @discardableResult
    func perform(_ change: ContactCommand, reviewing expected: ContactSnapshot.Message? = nil) async -> String? {
        guard writable, let api = studio.api, let before = snapshot else { return nil }
        generation = UUID()
        busy = true
        loading = false
        clearFeedback()
        defer { busy = false }
        do {
            let currentState = try await api.contacts()
            guard current, !Task.isCancelled else { return nil }
            snapshot = currentState
            guard before.live == currentState.live, before.localOnly == currentState.localOnly,
                  before.voiceCapture == currentState.voiceCapture, before.publicOrigin == currentState.publicOrigin,
                  before.rate == currentState.rate else {
                issue = "Delivery settings changed. Review them again before continuing."
                return nil
            }
            if change.action == "send" {
                guard let expected, change.id == expected.id, change.confirm == true,
                      currentState.canSend(expected), before.canSend(expected),
                      expected.sandbox || !studio.state.localOnly else {
                    issue = "The message, permission or delivery mode changed. Check the draft before sending."
                    return nil
                }
            }
            if change.action == "decide" || change.action == "resolve" {
                guard let expected, currentState.message(expected.id) == expected, change.id == expected.id,
                      change.approve != nil else { issue = "That message changed. Review its current status."; return nil }
                if change.action == "decide" && change.approve == true && !currentState.canReview(expected) {
                    issue = "This recipient permission is no longer available."
                    return nil
                }
            }
            if change.action == "configure" && change.live == true && (studio.state.localOnly || currentState.localOnly) {
                issue = "Allow online services first."
                return nil
            }
            let result = try await api.contact(change)
            guard current, !Task.isCancelled else { return nil }
            switch change.action {
            case "draft": notice = "Draft saved for review. Nothing was sent."
            case "decide": notice = change.approve == true ? "Approved. Sending is a separate step." : "Draft declined."
            case "send": notice = expected?.sandbox == true ? "Test recorded. Nothing left this office." : "Check the provider receipt below."
            case "resolve": notice = "Record updated. Nothing was resent."
            case "simulate": notice = "Test message added to the inbox."
            case "grant": notice = "Permission saved for this recipient."
            case "revoke": notice = "Permission revoked."
            case "identity": notice = "Address assigned."
            case "key": notice = change.key?.nonempty == nil ? "Saved credential removed." : "Credential saved with this office."
            default: notice = "Delivery settings updated."
            }
            let updated = try await api.contacts()
            guard current, !Task.isCancelled else { return nil }
            snapshot = updated
            await studio.refresh(force:true)
            return current ? result : nil
        } catch {
            guard current, !Task.isCancelled else { return nil }
            if let updated = try? await api.contacts(), current { snapshot = updated }
            switch error {
            case StudioError.server(429,_): issue = "The office reached its rate limit. Wait before trying again."
            case StudioError.server(409,_) where change.action == "identity":
                issue = "This address is already assigned for that channel. Find it under Addresses."
            case _ where change.action == "send":
                issue = "Check the message and provider receipt before taking another action. Agency won’t resend it."
            case _ where change.action == "key":
                issue = "Couldn’t update this credential. Check its format and the office’s secure storage."
            case StudioError.server(403,_): issue = "Check the room, recipient permission and delivery settings. An opt-out can block this recipient."
            default: issue = "Couldn’t confirm the change. Refresh and review the current record first."
            }
            return nil
        }
    }
}

struct ContactDesk: View {
    enum SectionChoice: String, CaseIterable { case inbox = "Messages", addresses = "Addresses", delivery = "Delivery", activity = "Activity" }
    @State private var model: ContactStore
    @State private var section = SectionChoice.inbox
    @State private var search = ""
    @State private var limit = 50
    @Environment(\.scenePhase) private var phase
    init(studio: Studio) { _model = State(initialValue:ContactStore(studio:studio)) }

    var body: some View {
        Form {
            if !model.current { Text("Only an office owner can open the Contact Desk.") }
            else if let state = model.snapshot {
                Section {
                    Label(state.mode,systemImage:state.live ? "antenna.radiowaves.left.and.right" : "lock.shield")
                        .font(.headline)
                    Text(state.blocked ? "Your office is local only. Return to the sandbox or review online access in Delivery." :
                        state.live ? "Real messages and calls can use provider credits. Each one needs your approval and a separate send." :
                        "Practice with email, phone calls and texts. Sandbox messages stay in this office.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Picker("View",selection:$section) {
                        ForEach(SectionChoice.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu)
                }
                ContactFeedback(model:model)
                switch section {
                case .inbox: messages(state)
                case .addresses: ContactAddresses(model:model,state:state)
                case .delivery: ContactDelivery(model:model,state:state)
                case .activity: ContactActivity(model:model,state:state)
                }
            } else if model.loading { ProgressView("Opening Contact Desk…") }
            else { ContactFeedback(model:model) }
        }
        .formStyle(.grouped)
        .navigationTitle("Contact Desk").inlineTitle()
        .task(id:phase == .active) { if phase == .active { await model.refresh() } }
        .onChange(of:model.studio.state.events.last(where:{ $0.kind.hasPrefix("contact.") })?.id) {
            if !model.busy { Task { await model.refresh() } }
        }
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItem(placement:.primaryAction) {
                Button("Refresh",systemImage:"arrow.clockwise") {
                    model.clearFeedback()
                    Task { await model.refresh() }
                }.disabled(model.busy || model.loading)
            }
        }
        .onChange(of:section) { search = ""; limit = 50; model.clearFeedback() }
    }

    @ViewBuilder private func messages(_ state: ContactSnapshot) -> some View {
        Section {
            if state.identities.isEmpty {
                NavigationLink { AddressEditor(model:model) } label: { Label("Assign an email or number",systemImage:"plus.circle") }
            } else {
                NavigationLink { ContactComposer(model:model) } label: { Label("New message or call",systemImage:"square.and.pencil") }
                    .disabled(state.blocked)
                if !state.live {
                    NavigationLink { TestIntake(model:model) } label: { Label("Try an incoming message",systemImage:"tray.and.arrow.down") }
                }
            }
            Button("Manage addresses and permissions") { section = .addresses }
            Button("Connect Resend or Twilio") { section = .delivery }
        }
        let matches = state.messages.reversed().filter { item in
            search.trimmed.isEmpty || [item.recipient,item.summary,item.channel.name,model.room(item.room),item.label]
                .contains(where:{ $0.localizedStandardContains(search.trimmed) })
        }
        Section("Messages") {
            if state.messages.isEmpty { Text("You’ll find incoming messages, drafts and provider receipts here.").foregroundStyle(.secondary) }
            else { TextField("Search messages",text:$search).privacySensitive() }
            ForEach(matches.prefix(limit)) { message in
                NavigationLink {
                    ContactMessageView(model:model,id:message.id)
                } label: {
                    VStack(alignment:.leading,spacing:4) {
                        Label(message.recipient,systemImage:message.channel.icon).font(.headline).lineLimit(2)
                        Text(message.summary).lineLimit(2)
                        Text([message.sandbox ? "Sandbox" : "Live",message.label,model.room(message.room),message.created.shortTime].joined(separator:" · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical,4).privacySensitive()
                }
            }
            if matches.count > limit { Button("Show more") { limit += 50 } }
            if !state.messages.isEmpty && matches.isEmpty { Text("No matching messages.") }
        }
    }
}

private struct ContactFeedback: View {
    let model: ContactStore
    var body: some View {
        if model.busy { ProgressView("Updating your office…") }
        if let issue = model.issue { Text(issue).foregroundStyle(.red) }
        else if let notice = model.notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
    }
}

private struct AddressField: View {
    let title: String
    let channel: ContactChannel
    @Binding var value: String
    var body: some View {
        TextField(title,text:$value,prompt:Text(channel.placeholder)).rawInput().privacySensitive()
            #if os(iOS)
            .keyboardType(channel == .email ? .emailAddress : .phonePad)
            #endif
        if value.nonempty != nil && channel.address(value) == nil {
            Text(channel == .email ? "Enter one email address." : "Include the + and country code.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct ContactAddresses: View {
    let model: ContactStore
    let state: ContactSnapshot
    @State private var search = ""
    @State private var revoke: ContactSnapshot.Grant?
    var body: some View {
        Section("Addresses and numbers") {
            NavigationLink { AddressEditor(model:model) } label: { Label("Assign an address",systemImage:"plus") }
            if !state.identities.isEmpty { TextField("Find a room, person or address",text:$search).privacySensitive() }
            ForEach(state.identities.filter(matches)) { item in
                VStack(alignment:.leading,spacing:6) {
                    Label(item.name,systemImage:item.channel.icon).font(.headline)
                    Text(item.address).textSelection(.enabled)
                    Text([item.channel.name,model.room(item.room),model.person(item.actor),item.shared ? "Shared" : "Individual"].joined(separator:" · "))
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink("Give recipient permission") { PermissionEditor(model:model,address:item) }
                        .disabled(state.blocked)
                    if !state.live {
                        NavigationLink("Try an incoming message") { TestIntake(model:model,selected:item.id) }
                    }
                }.padding(.vertical,5).privacySensitive()
            }
        }
        Section("Recipient permissions") {
            if state.grants.isEmpty { Text("Choose an address above to allow one recipient.").foregroundStyle(.secondary) }
            ForEach(state.grants.reversed()) { grant in
                VStack(alignment:.leading,spacing:5) {
                    Text(grant.recipient).font(.headline)
                    Text([state.identity(grant.identity)?.name ?? "",model.person(grant.actor),
                          grant.sandbox ? "Sandbox" : "Live",grant.scope].joined(separator:" · "))
                        .foregroundStyle(.secondary).font(.footnote)
                    if grant.active {
                        Button("Revoke permission",role:.destructive) { revoke = grant }.disabled(!model.writable)
                    }
                }.privacySensitive()
            }
        }
        .confirmationDialog("Revoke permission?",isPresented:Binding(get:{revoke != nil},set:{if !$0 { revoke = nil }}),
                            titleVisibility:.visible,presenting:revoke) { item in
            Button("Revoke",role:.destructive) { Task { await model.perform(.init(action:"revoke",id:item.id)) } }
        } message: { item in Text("This permission to contact \(item.recipient) will stop working immediately.") }
    }
    private func matches(_ item: ContactSnapshot.Address) -> Bool {
        guard let query = search.nonempty else { return true }
        return [item.name,item.address,model.room(item.room),model.person(item.actor),item.channel.name]
            .contains(where:{ $0.localizedStandardContains(query) })
    }
}

private struct AddressEditor: View {
    let model: ContactStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var roomID = ""
    @State private var actorID = ""
    @State private var channel = ContactChannel.email
    @State private var address = ""
    @State private var shared = false

    private var room: String { roomID.nonempty ?? model.rooms.first?.id ?? "" }
    private var people: [Agent] { model.members(room) }
    private var actor: String { actorID.nonempty ?? people.first?.id ?? "" }
    private var duplicate: Bool {
        model.snapshot?.identities.contains { $0.channel == channel && $0.address == channel.address(address) } == true
    }
    private var valid: Bool {
        model.writable && !duplicate && !room.isEmpty && people.contains(where:{ $0.id == actor })
            && channel.address(address) != nil && name.nonempty != nil && name.trimmed.utf8.count <= 128
    }
    var body: some View {
        Form {
            ContactFeedback(model:model)
            if model.rooms.isEmpty {
                Text("Invite a specialist to a room before assigning an address.")
                ForEach(model.studio.state.rooms) { item in
                    NavigationLink(item.name) { RoomPeople(id:item.id) }
                }
            } else {
                Section {
                    Picker("Channel",selection:$channel) {
                        ForEach(ContactChannel.allCases) { Label($0.name,systemImage:$0.icon).tag($0) }
                    }.onChange(of:channel) { address = "" }
                    TextField("Name this address",text:$name)
                    AddressField(title:channel == .email ? "Sender email" : "Your number",channel:channel,value:$address)
                    if duplicate { Text("This address is already assigned. Find it under Addresses.").foregroundStyle(.secondary) }
                } footer: {
                    Text(channel == .email ? "Use a sender address you control. A live sender needs a verified Resend domain." :
                         "Use a number you control. Assign calls and texts separately even if they use the same number.")
                }
                Section {
                    Picker("Room",selection:Binding(get:{room},set:{roomID = $0; actorID = ""})) {
                        ForEach(model.rooms) { Text($0.name).tag($0.id) }
                    }
                    Picker("Assigned to",selection:Binding(get:{actor},set:{actorID = $0})) {
                        ForEach(people) { Text(model.person($0.id)).tag($0.id) }
                    }
                    Toggle("Share with this room",isOn:$shared)
                } header: { Text("Who can use it") } footer: {
                    Text(shared ? "Other people in this room can receive their own recipient permissions." :
                         "Only the assigned specialist can receive recipient permissions for this address.")
                }
                Button("Assign address") {
                    guard valid, let value = channel.address(address) else { return }
                    let action = ContactCommand(action:"identity",name:name.trimmed,room:room,actor:actor,
                                                channel:channel,address:value,shared:shared)
                    Task { if await model.perform(action) != nil { dismiss() } }
                }.disabled(!valid)
            }
        }
        .formStyle(.grouped).navigationTitle("Assign an address").inlineTitle()
        .onAppear { model.clearFeedback() }
    }
}

private struct PermissionEditor: View {
    let model: ContactStore
    let address: ContactSnapshot.Address
    var reply: ContactSnapshot.Message? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var actorID = ""
    @State private var input = ""
    @State private var ongoing = false
    @State private var confirm = false
    private var actor: String { actorID.nonempty ?? address.actor }
    private var recipient: String? { address.channel.address(reply?.from ?? input) }
    private var valid: Bool {
        guard model.writable, let state = model.snapshot, !state.blocked, state.identity(address.id) == address,
              model.members(address.room).contains(where:{ $0.id == actor }), recipient != nil else { return false }
        return reply == nil || (reply?.identity == address.id && reply?.sandbox != state.live && reply?.inbound == true)
    }
    var body: some View {
        Form {
            ContactFeedback(model:model)
            Section {
                LabeledContent("From",value:address.label).privacySensitive()
                if let reply { LabeledContent("Reply to",value:reply.from).privacySensitive() }
                else { AddressField(title:"Recipient",channel:address.channel,value:$input) }
                if address.shared {
                    Picker("Specialist",selection:Binding(get:{actor},set:{actorID = $0})) {
                        ForEach(model.members(address.room)) { Text(model.person($0.id)).tag($0.id) }
                    }
                } else { LabeledContent("Specialist",value:model.person(actor)) }
                Picker("Permission",selection:$ongoing) {
                    Text("One message").tag(false)
                    Text("Until revoked").tag(true)
                }
            } header: { Text(model.snapshot?.mode ?? "Recipient") } footer: {
                Text("Only this sender can use this permission to contact this recipient. You still approve and send every message separately.")
            }
            Button("Give permission") { confirm = true }.disabled(!valid)
        }
        .formStyle(.grouped).navigationTitle("Recipient permission").inlineTitle()
        .onAppear { model.clearFeedback() }
        .confirmationDialog("Give \(model.person(actor)) permission?",isPresented:$confirm,titleVisibility:.visible) {
            Button("Give permission") {
                guard valid, let recipient else { return }
                let action = ContactCommand(action:"grant",actor:actor,identity:address.id,recipient:recipient,durable:ongoing)
                Task { if await model.perform(action) != nil { dismiss() } }
            }
        } message: {
            Text("\(model.snapshot?.mode ?? "") · \(address.address) → \(recipient ?? ""). \(ongoing ? "Until revoked." : "One message only.")")
        }
    }
}

private struct ContactComposer: View {
    let model: ContactStore
    var reply: ContactSnapshot.Message? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var grantID = ""
    @State private var subject = ""
    @State private var text = ""
    private var grants: [ContactSnapshot.Grant] { model.snapshot?.availableGrants(replyingTo:reply) ?? [] }
    private var selection: String { grantID.nonempty ?? grants.first?.id ?? "" }
    private var address: ContactSnapshot.Address? {
        guard let grant = grants.first(where:{ $0.id == selection }) else { return nil }
        return model.snapshot?.identity(grant.identity)
    }
    private var command: ContactCommand? {
        guard let state = model.snapshot else { return nil }
        return .draft(in:state,grant:selection,reply:reply,subject:subject,text:text)
    }
    var body: some View {
        Form {
            ContactFeedback(model:model)
            if let state = model.snapshot {
                if grants.isEmpty {
                    Section("Choose a sender and recipient") {
                        Text("Give permission for this recipient before drafting.")
                        ForEach(state.identities.filter { reply == nil || $0.id == reply?.identity }) { item in
                            NavigationLink(item.label) { PermissionEditor(model:model,address:item,reply:reply) }
                        }
                    }
                } else {
                    Section {
                        Picker("To",selection:Binding(get:{selection},set:{grantID = $0})) {
                            ForEach(grants) { item in
                                let source = state.identity(item.identity)
                                Text("\(item.recipient) · \(source?.name ?? "") · \(model.person(item.actor))").tag(item.id)
                            }
                        }.privacySensitive()
                        if let address {
                            LabeledContent("From",value:address.address).privacySensitive()
                            LabeledContent("Room",value:model.room(address.room))
                            MessageFields(channel:address.channel,live:state.live,subject:$subject,text:$text)
                            if address.channel == .call {
                                Text("Twilio plays a synthetic voice notice, reads these exact words, then hangs up.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    } header: { Text(state.mode) } footer: {
                        Text("Save a private draft here. Open it in Messages to review, approve or decline it.")
                    }
                    Button("Save draft for review") {
                        guard let command else { return }
                        Task { if await model.perform(command) != nil { dismiss() } }
                    }.disabled(!model.writable || command == nil)
                }
            }
        }
        .formStyle(.grouped).navigationTitle(reply == nil ? "New draft" : "Draft a reply").inlineTitle()
        .onAppear { model.clearFeedback() }
    }
}

private struct MessageFields: View {
    let channel: ContactChannel
    let live: Bool
    @Binding var subject: String
    @Binding var text: String
    var body: some View {
        if channel == .email { TextField(live ? "Subject" : "Subject (optional)",text:$subject).privacySensitive() }
        TextField(channel == .call ? "Words to read aloud" : "Message",text:$text,axis:.vertical)
            .lineLimit(4...12).privacySensitive()
        if channel == .sms { Text("\(text.unicodeScalars.count) / 1,600 characters").font(.caption) }
        if channel == .call { Text("\(text.utf8.count) / 600 bytes").font(.caption) }
    }
}

private struct TestIntake: View {
    let model: ContactStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String
    init(model: ContactStore, selected: String = "") {
        self.model = model
        _selected = State(initialValue:selected)
    }
    @State private var from = ""
    @State private var subject = ""
    @State private var text = ""
    private var current: String { selected.nonempty ?? model.snapshot?.identities.first?.id ?? "" }
    var body: some View {
        Form {
            ContactFeedback(model:model)
            if let state = model.snapshot, !state.live, let address = state.identity(current) {
                Section {
                    Picker("Send to",selection:Binding(get:{current},set:{ selected = $0; from = "" })) {
                        ForEach(state.identities) { Text($0.label).tag($0.id) }
                    }
                    AddressField(title:"Test sender",channel:address.channel,value:$from)
                    MessageFields(channel:address.channel,live:false,subject:$subject,text:$text)
                } footer: {
                    Text("This creates a test message in your private inbox. No provider connection or actual call is made.")
                }
                Button("Add test message") {
                    guard let sender = address.channel.address(from) else { return }
                    let change = ContactCommand(action:"simulate",identity:address.id,
                        subject:address.channel == .email ? subject : nil,text:text,from:sender)
                    Task { if await model.perform(change) != nil { dismiss() } }
                }
                .disabled(!model.writable || address.channel.address(from) == nil ||
                          !address.channel.accepts(subject:subject,text:text,live:false))
            } else { Text("Switch to the sandbox first.") }
        }
        .formStyle(.grouped).navigationTitle("Test the inbox").inlineTitle()
        .onAppear { model.clearFeedback() }
    }
}

private struct ContactMessageView: View {
    struct Review: Identifiable {
        enum Step { case approve, decline, deliver, reconcile }
        let id = UUID()
        let step: Step
        let item: ContactSnapshot.Message
        let change: ContactCommand
        var title: String {
            switch step {
            case .approve: "Approve this draft?"
            case .decline: "Decline this draft?"
            case .deliver: item.sandbox ? "Record sandbox delivery?" :
                item.channel == .call ? "Call this number now?" : "Send to a real recipient?"
            case .reconcile: "Record the verified outcome?"
            }
        }
        var button: String {
            switch step {
            case .approve: "Approve draft"
            case .decline: "Decline"
            case .deliver: item.sandbox ? "Record test" : item.channel == .call ? "Call now" : "Send now"
            case .reconcile: "Record outcome"
            }
        }
        var explanation: String {
            switch step {
            case .approve: "Approve the exact text for \(item.to). You’ll choose separately whether to send it."
            case .decline: "No message will be sent."
            case .deliver: item.sandbox ? "This local test stays in the office." :
                "\(item.channel.name) from \(item.from) to \(item.to) using \(item.channel.provider). Charges may apply."
            case .reconcile: "This updates the receipt only. Agency will not send the message again."
            }
        }
    }
    let model: ContactStore
    let id: String
    @State private var review: Review?
    @State private var accepted: Bool?
    @State private var receipt = ""

    var body: some View {
        Form {
            ContactFeedback(model:model)
            if let state = model.snapshot, let item = state.message(id) {
                Section {
                    Label(item.label,systemImage:item.channel.icon).font(.headline)
                    LabeledContent("From",value:item.from)
                    LabeledContent("To",value:item.to)
                    LabeledContent("Room",value:model.room(item.room))
                    LabeledContent("Specialist",value:model.person(item.actor))
                    if let at = item.created.instant { LabeledContent("Created",value:at.formatted()) }
                } header: { Text((item.sandbox ? "Sandbox · " : "Live · ") + item.channel.name) }
                Section {
                    if item.inbound { Text("Check the sender and content before acting. This message stays out of model prompts.").font(.footnote) }
                    else if item.channel == .call {
                        Text("Calls begin with “This is a synthetic voice message.”").font(.footnote)
                    }
                    if !item.subject.isEmpty { Text(verbatim:item.subject).font(.headline).textSelection(.enabled) }
                    Text(verbatim:item.text).textSelection(.enabled)
                }
                if !item.providerId.isEmpty && !item.sandbox {
                    LabeledContent("Provider receipt",value:item.providerId).textSelection(.enabled)
                }
                controls(item,state:state)
            }
        }
        .privacySensitive().formStyle(.grouped).navigationTitle("Message").inlineTitle()
        .onAppear { model.clearFeedback() }
        .refreshable { await model.refresh() }
        .confirmationDialog(review?.title ?? "",isPresented:Binding(get:{ review != nil },set:{ if !$0 { review = nil } }),
                            titleVisibility:.visible,presenting:review) { choice in
            Button(choice.button,role:choice.step == .decline || (choice.step == .deliver && !choice.item.sandbox) ? .destructive : nil) {
                Task { await model.perform(choice.change,reviewing:choice.item) }
            }
        } message: { choice in Text(choice.explanation) }
    }

    @ViewBuilder private func controls(_ item: ContactSnapshot.Message, state: ContactSnapshot) -> some View {
        if item.inbound {
            if item.sandbox != state.live && !state.blocked {
                NavigationLink("Draft a reply") { ContactComposer(model:model,reply:item) }
            } else { Text("Switch to the original delivery mode to reply.") }
        } else if item.status == "pending" {
            Section {
                Button("Approve draft") {
                    review = Review(step:.approve,item:item,change:.init(action:"decide",id:id,approve:true))
                }.disabled(!model.writable || !state.canReview(item))
                Button("Decline",role:.destructive) {
                    review = Review(step:.decline,item:item,change:.init(action:"decide",id:id,approve:false))
                }.disabled(!model.writable)
            } footer: { Text(state.canReview(item) ? "Approving leaves the message unsent." : "Check the permission and original delivery mode.") }
        } else if item.status == "approved" {
            Button(item.sandbox ? "Record a sandbox send" : item.channel == .call ? "Review call" : "Review delivery") {
                review = Review(step:.deliver,item:item,change:.init(action:"send",id:id,confirm:true))
            }.disabled(!model.writable || !state.canSend(item))
            if !state.canSend(item) { Text("Check the original permission, delivery mode and provider settings.") }
        } else if item.status == "uncertain" {
            Section {
                Text("Check the provider’s records before taking further action. Agency won’t retry this message.")
                Picker("Verified outcome",selection:$accepted) {
                    Text("Choose an outcome").tag(nil as Bool?)
                    Text("Provider accepted").tag(true as Bool?)
                    Text("Failed").tag(false as Bool?)
                }
                if accepted == true { TextField("Provider receipt ID",text:$receipt).rawInput() }
                Button("Review outcome") {
                    guard let accepted else { return }
                    review = Review(step:.reconcile,item:item,change:.init(action:"resolve",id:id,
                        text:accepted ? receipt.trimmed : nil,confirm:true,approve:accepted))
                }.disabled(!model.writable || accepted == nil || (accepted == true && receipt.trimmed.isEmpty))
            }
        } else if item.status == "accepted" {
            Text("The provider accepted the request. Delivery or pickup has not been confirmed.")
        } else if item.status == "sending" {
            Button("Check receipt") { Task { await model.refresh() } }
        }
    }
}

private struct ContactDelivery: View {
    let model: ContactStore
    let state: ContactSnapshot
    @State private var allowHosted = false

    var body: some View {
        if state.localOnly {
            Section {
                Button("Allow online services") { allowHosted = true }.disabled(!model.writable)
            } footer: {
                Text("You can practice in the sandbox while the office is local only.")
            }
            .confirmationDialog("Allow online services for this office?",isPresented:$allowHosted,titleVisibility:.visible) {
                Button("Allow online services") {
                    Task {
                        guard model.current, !model.busy else { return }
                        if await model.studio.submit(.init(action:"localOnly",enabled:false)) != nil { await model.refresh() }
                    }
                }
            } message: {
                Text("Online services may use plan credits. You’ll still choose separately whether to enable real delivery.")
            }
        }
        Section {
            Link("Open Resend and sign in",destination:URL(string:"https://resend.com/api-keys")!)
            ContactCredential(model:model,name:"Resend API key",provider:"resend")
            ContactCredential(model:model,name:"Webhook signing secret",provider:"resendWebhook")
            Link("Manage Resend webhooks",destination:URL(string:"https://resend.com/webhooks")!)
        } header: { Text("Email") } footer: {
            Text("Use a verified sender domain. To receive mail, enable receiving and select email.received in Resend.")
        }
        Section {
            Link("Open Twilio and sign in",destination:URL(string:"https://www.twilio.com/console")!)
            ContactCredential(model:model,name:"Account SID",provider:"twilioSid")
            ContactCredential(model:model,name:"Auth token",provider:"twilio")
        } header: { Text("Text messages and calls") } footer: {
            Text("Use a number you control. These credentials belong to the same Twilio account.")
        }
        DeliveryPolicy(model:model,initial:state)
            .id("\(state.live)-\(state.voiceCapture)-\(state.rate)-\(state.publicOrigin)-\(state.localOnly)")
        if !state.publicOrigin.isEmpty {
            Section {
                endpoint("Resend · email.received","resend")
                endpoint("Twilio · incoming message or call","twilio")
                DisclosureGroup("Custom inbound relay") {
                    endpoint("Signed-in relay","inbound")
                    ContactCredential(model:model,name:"Inbound bearer token",provider:"inbound")
                }
            } header: { Text("Incoming webhooks") } footer: {
                Text("Use POST with these exact addresses. The office must be reachable over HTTPS with live delivery enabled.")
            }
        }
    }

    private func endpoint(_ label: String,_ name: String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.subheadline.weight(.medium))
            Text(verbatim:state.publicOrigin + "/api/contact/" + name).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}

private struct ContactCredential: View {
    let model: ContactStore
    let name, provider: String
    @State private var value = ""
    @State private var expanded = false
    @State private var removing = false
    private var configured: Bool { model.snapshot?.configured(provider) == true }
    private var valid: Bool {
        guard let clean = value.nonempty, clean.utf8.count <= 8192,
              !clean.contains(where:{ $0.isNewline || $0 == "\0" }) else { return false }
        if provider == "twilioSid" { return clean.count == 34 && clean.hasPrefix("AC") && clean.dropFirst(2).allSatisfy(\.isHexDigit) }
        if provider == "inbound" { return clean.utf8.count >= 32 }
        return true
    }
    var body: some View {
        DisclosureGroup(isExpanded:$expanded) {
            SecureField(name,text:$value).rawInput().privacySensitive().disabled(model.busy)
            Text("Stored in the credential store on \(model.studio.state.host). Saving does not test or send anything.")
                .font(.footnote).foregroundStyle(.secondary)
            if provider == "inbound" { Text("Use a random token of at least 32 characters.").font(.footnote) }
            Button(configured ? "Replace credential" : "Save credential") {
                guard valid else { return }
                let input = ContactCommand(action:"key",provider:provider,key:value.trimmed)
                value = ""
                Task { if await model.perform(input) != nil { expanded = false } }
            }.disabled(!valid || !model.writable)
            if configured {
                Button("Remove saved credential",role:.destructive) { removing = true }.disabled(!model.writable)
            }
        } label: {
            LabeledContent(name,value:configured ? "Configured" : "Add")
        }
        .onChange(of:expanded) { if !expanded { value = "" } }
        .onDisappear { value = "" }
        .confirmationDialog("Remove \(name)?",isPresented:$removing,titleVisibility:.visible) {
            Button("Remove",role:.destructive) {
                value = ""
                Task {
                    if await model.perform(.init(action:"key",provider:provider,key:"",confirm:true)) != nil { expanded = false }
                }
            }
        } message: { Text("This removes the office’s saved value. A credential supplied by the host environment may still be available.") }
    }
}

private struct DeliveryPolicy: View {
    let model: ContactStore
    @State private var origin: String
    @State private var rate: Int
    @State private var live: Bool
    @State private var transcribe: Bool
    @State private var confirm = false
    @State private var clarifySpeech = false

    init(model: ContactStore, initial: ContactSnapshot) {
        self.model = model
        _origin = State(initialValue:initial.publicOrigin)
        _rate = State(initialValue:initial.rate)
        _live = State(initialValue:initial.live)
        _transcribe = State(initialValue:initial.voiceCapture)
    }
    private var command: ContactCommand? {
        ContactCommand.settings(live:live,voiceCapture:transcribe,origin:origin,rate:rate)
    }
    var body: some View {
        Section {
            TextField("Public HTTPS address for incoming messages",text:$origin,prompt:Text("https://office.example.com")).rawInput()
            Stepper("Up to \(rate) per minute",value:$rate,in:1...60)
            Toggle("Real delivery and incoming webhooks",isOn:$live)
                .onChange(of:live) { if !live { transcribe = false } }
            if live {
                Toggle("Transcribe incoming calls with Twilio",isOn:Binding(get:{transcribe},set:{ next in
                    if next { clarifySpeech = true } else { transcribe = false }
                }))
                if model.snapshot?.localOnly == true { Text("Allow online services above to enable real delivery.") }
            }
            if command == nil { Text("Use a public HTTPS domain without a port or path. Call transcription requires a domain.") }
            Button("Review delivery settings") { confirm = true }
                .disabled(!model.writable || command == nil || live && model.snapshot?.localOnly == true)
        } header: { Text("Delivery settings") } footer: {
            Text("Connecting an account doesn’t enable delivery. Check your sender, recipient permission and provider charges first.")
        }
        .confirmationDialog("Let Twilio transcribe incoming calls?",isPresented:$clarifySpeech,titleVisibility:.visible) {
            Button("Allow transcription") { transcribe = true }
        } message: {
            Text("Callers will hear a notice before leaving one message. Twilio processes their speech and may charge for it. Confirm you have permission before continuing.")
        }
        .confirmationDialog(live ? "Enable real delivery?" : "Use the sandbox?",isPresented:$confirm,titleVisibility:.visible) {
            Button(live ? "Enable real delivery" : "Use sandbox",role:live ? .destructive : nil) {
                if let command { Task { await model.perform(command) } }
            }
        } message: {
            Text(live ? "Approved email, texts and calls can reach real recipients after a separate Send. Provider charges can apply. Changing this setting sends nothing." :
                 "Incoming webhooks and external delivery will be off. You can practice with test messages.")
        }
    }
}

private struct ContactActivity: View {
    let model: ContactStore
    let state: ContactSnapshot
    @State private var triggerRoom = ""
    @State private var editing: WakeSchedule?
    @State private var limit = 50
    private var rooms: [Room] {
        model.studio.state.rooms.filter { room in state.identities.contains { $0.room == room.id } }
    }
    private var selected: String { triggerRoom.nonempty ?? rooms.first?.id ?? "" }
    var body: some View {
        Section("Message report") {
            LabeledContent("Received",value:count("received"))
            LabeledContent("Needs review",value:count("pending"))
            LabeledContent("Approved · unsent",value:count("approved"))
            LabeledContent("Sandbox tests",value:count("sandbox"))
            LabeledContent("Accepted by provider",value:count("accepted"))
            LabeledContent("Declined",value:count("denied"))
            LabeledContent("Failed",value:count("failed"))
            LabeledContent("Check receipt",value:count("uncertain"))
        }
        if !rooms.isEmpty {
            Section {
                Picker("Room",selection:Binding(get:{selected},set:{triggerRoom = $0})) {
                    ForEach(rooms) { Text($0.name).tag($0.id) }
                }
                Button("Review an incoming message trigger") {
                    guard let room = model.studio.state.room(selected) else { return }
                    editing = WakeSchedule(name:"Review the inbox",preset:room.preset,room:selected,
                        brief:"Remind the owner to check the Contact Desk. Do not infer private message contents or contact anyone.",
                        zone:TimeZone.current.identifier,model:model.studio.preferredModel,trigger:"inbound")
                }.disabled(!model.writable)
                ForEach(model.studio.state.schedules.filter { $0.room == selected && $0.trigger == "inbound" }) { item in
                    Button("\(item.name) · \(item.paused ? "Paused" : "Active")") { editing = item }
                }
            } header: { Text("Incoming message triggers") } footer: {
                Text("The team sees only that a message arrived in the selected room. Sandbox arrivals can also trigger work. Addresses and message contents remain private.")
            }
            .sheet(item:$editing) { ScheduleEditor(initial:$0).editorSheet() }
        }
        Section("Office activity") {
            if state.audit.isEmpty { Text("No contact events yet.").foregroundStyle(.secondary) }
            ForEach(state.audit.reversed().prefix(limit)) { event in
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:event.text)
                    Text([event.at.shortTime,ContactChannel(rawValue:event.channel)?.name,
                          event.actor.nonempty.map(model.person)].compactMap { $0 }.joined(separator:" · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if state.audit.count > limit { Button("Show more") { limit += 50 } }
        }
    }
    private func count(_ status: String) -> String { String(state.messages.filter { $0.status == status }.count) }
}
