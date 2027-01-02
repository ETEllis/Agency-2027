import Foundation
import Testing
@testable import Agency

@Test func contactFormatsMatchEachChannelAndKeepCredentialsInTheBody() throws {
    #expect(ContactChannel.email.address("  sender@EXAMPLE.COM  ") == "sender@example.com")
    #expect(ContactChannel.email.address("Name <sender@example.com>") == nil)
    #expect(ContactChannel.sms.address("+1 (202) 555-0100") == "+12025550100")
    #expect(ContactChannel.call.address("2025550100") == nil)
    #expect(ContactChannel.call.address("+0 202 555 0100") == nil)
    #expect(!ContactChannel.email.accepts(subject:"",text:"text",live:true))
    #expect(ContactChannel.email.accepts(subject:"",text:"text",live:false))
    #expect(!ContactChannel.email.accepts(subject:"x\ny",text:"text",live:false))
    #expect(!ContactChannel.sms.accepts(subject:"",text:String(repeating:"a",count:1601),live:false))
    #expect(!ContactChannel.call.accepts(subject:"",text:String(repeating:"界",count:201),live:true))
    #expect(ContactCommand.settings(live:false,voiceCapture:true,origin:"https://mail.example.com",rate:1) == nil)
    #expect(ContactCommand.settings(live:true,voiceCapture:true,origin:"",rate:1) == nil)
    #expect(ContactCommand.settings(live:true,voiceCapture:true,origin:"https://mail.example.com/",rate:1)?.publicOrigin == "https://mail.example.com")
    for bad in ["http://office.example.com","https://secret@office.example.com","https://office.example.com/path",
                "https://example.com:443","https://example.com/?key=bad","https://example.com/#private"] {
        #expect(ContactCommand.settings(live:true,voiceCapture:false,origin:bad,rate:1) == nil)
    }
    let secret = UUID().uuidString
    let api = StudioAPI(try OfficeIdentity("https://desk.example.invalid",token:UUID().uuidString))
    let request = try api.contactRequest(.init(action:"key",provider:"twilio",key:secret),requestID:UUID())
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://desk.example.invalid/api/contact/action")
    #expect(request.httpBody?.contains(Data(secret.utf8)) == true)
    #expect(request.allHTTPHeaderFields?.values.contains(where:{ $0.contains(secret) }) == false)
    let a = try api.contactRequest(.init(action:"send",id:"draft",confirm:true),requestID:UUID())
    let b = try api.contactRequest(.init(action:"send",id:"draft",confirm:true),requestID:UUID())
    #expect(a.value(forHTTPHeaderField:"Idempotency-Key") == b.value(forHTTPHeaderField:"Idempotency-Key"))
}

@Test func contactDeliveryRequiresAnExactGrantAndASeparateApprovedDraft() {
    let origin = ContactSnapshot.Address(id:"sender",name:"News",room:"desk",actor:"lead",
        channel:.email,address:"office@example.org",shared:false)
    let grant = ContactSnapshot.Grant(id:"grant",identity:"sender",actor:"lead",recipient:"reader@example.net",
        remaining:1,revoked:false,sandbox:false)
    func contact(_ status: String, to: String = "reader@example.net", sandbox: Bool = false) -> ContactSnapshot.Message {
        .init(id:"draft",identity:origin.id,room:"desk",actor:"lead",channel:.email,direction:"outbound",
              from:origin.address,to:to,subject:"Story",text:"Draft",status:status,created:"",grant:grant.id,
              sandbox:sandbox,providerId:"",replyTo:"")
    }
    func state(_ item: ContactSnapshot.Message, live: Bool = true, localOnly: Bool = false,
               provider: Bool = true) -> ContactSnapshot {
        .init(live:live,localOnly:localOnly,voiceCapture:false,publicOrigin:"",rate:3,
              providers:[.init(id:"resend",configured:provider)],identities:[origin],grants:[grant],messages:[item],audit:[])
    }
    let approved = contact("approved")
    #expect(state(approved).canSend(approved))
    #expect(!state(approved,localOnly:true).canSend(approved))
    #expect(!state(approved,live:false).canSend(approved))
    #expect(!state(approved,provider:false).canSend(approved))
    #expect(!state(approved).canSend(contact("approved",to:"someone-else@example.net")))
    #expect(!state(approved).canSend(contact("approved",sandbox:true)))
    for status in ["pending","sending","failed","denied","uncertain","accepted","sandbox","received"] {
        let item = contact(status)
        #expect(!state(item).canSend(item))
    }
}

#if os(macOS)
@Test @MainActor func contactDeskRunsAllThreeChannelsInASandboxWhenRequested() async throws {
    guard let helper = ProcessInfo.processInfo.environment["AGENCY_VERIFY_CONTACT_OFFICE"] else { return }
    try await withTestOffice(helper) { studio,_,_ in
        let desk = ContactStore(studio:studio)
        await desk.refresh()
        let current = try #require(desk.snapshot)
        try #require(current.localOnly && !current.live && !current.voiceCapture)
        try #require(desk.members("desk").contains(where:{ $0.id == "director.lead" }))
        for channel in ContactChannel.allCases {
            let sender = channel == .email ? "office@example.invalid" : "+12025550100"
            let recipient = channel == .email ? "reader@example.invalid" : "+12025550101"
            let assigned = await desk.perform(.init(action:"identity",name:"Sandbox \(channel.name)",room:"desk",
                                                    actor:"director.lead",channel:channel,address:sender,shared:channel == .sms))
            let identity = try #require(assigned)
            let incomingID = await desk.perform(.init(action:"simulate",identity:identity,text:"Private sample request",from:recipient))
            let inbound = try #require(desk.snapshot?.message(incomingID ?? ""))
            try #require(inbound.inbound && inbound.sandbox && inbound.status == "received")
            #expect(desk.snapshot?.availableGrants(replyingTo:inbound).isEmpty == true)
            let permission = await desk.perform(.init(action:"grant",actor:"director.lead",identity:identity,
                                                     recipient:recipient,durable:channel == .sms))
            let grantID = try #require(permission)
            let allowed = try #require(desk.snapshot)
            let draft = try #require(ContactCommand.draft(in:allowed,grant:grantID,reply:inbound,
                                                          subject:"Sandbox sample",text:"Private sample reply"))
            let drafted = await desk.perform(draft)
            let messageID = try #require(drafted)
            let pending = try #require(desk.snapshot?.message(messageID))
            try #require(pending.sandbox && pending.replyTo == inbound.id && pending.status == "pending")
            let rejected = await desk.perform(.init(action:"send",id:messageID,confirm:true),reviewing:pending)
            #expect(rejected == nil)
            let decision = await desk.perform(.init(action:"decide",id:messageID,approve:true),reviewing:pending)
            #expect(decision == messageID)
            let approved = try #require(desk.snapshot?.message(messageID))
            try #require(approved.status == "approved" && approved.sandbox && studio.state.jobs.isEmpty)
            let noConfirmation = await desk.perform(.init(action:"send",id:messageID),reviewing:approved)
            #expect(noConfirmation == nil)
            let confirmed = await desk.perform(.init(action:"send",id:messageID,confirm:true),reviewing:approved)
            #expect(confirmed == messageID)
            let final = try #require(desk.snapshot?.message(messageID))
            #expect(final.status == "sandbox" && final.providerId.isEmpty)
            let repeated = await desk.perform(.init(action:"send",id:messageID,confirm:true),reviewing:approved)
            #expect(repeated == nil)
            if channel == .sms {
                #expect(desk.snapshot?.availableGrants().contains(where:{ $0.id == grantID }) == true)
                let revoked = await desk.perform(.init(action:"revoke",id:grantID))
                #expect(revoked == grantID)
            }
            #expect(desk.snapshot?.availableGrants().contains(where:{ $0.id == grantID }) == false)
        }
        let complete = try #require(desk.snapshot)
        #expect(complete.messages.count == 6)
        #expect(complete.messages.allSatisfy { $0.sandbox })
        #expect(complete.audit.filter { $0.kind == "sandbox" }.count == 3)
        #expect(complete.audit.allSatisfy { !$0.text.contains("Private sample") })
        #expect(studio.state.events.filter { $0.kind == "contact.received" }.count == 3)
        #expect(studio.state.events.allSatisfy { !$0.text.contains("Private sample") && !$0.text.contains("@example.invalid") && !$0.text.contains("+1202") })
        #expect(studio.state.jobs.isEmpty && studio.state.localOnly)
        print("Contact Desk sandbox: \(complete.messages.count) messages, \(complete.audit.count) events, email, SMS, phone, no provider sends.")
        studio.disconnect()
        let stale = await desk.perform(.init(action:"revoke",id:"stale"))
        #expect(!desk.current && stale == nil)
    }
}
#endif
