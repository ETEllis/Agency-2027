import Foundation
import SwiftUI
import CoreImage

/// Invitations carry a fresh, short-lived capability. They never share
/// the credentials of the receiving or issuing client.
struct OfficeInvitation: Decodable, Sendable {
    let origin: String
    let pin: String
    let ticket: String

    private static func isBase64URL(_ s: String) -> Bool {
        s.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }
    /// Public invitations have a standard CA-validated DNS origin. Address
    /// literals belong exclusively to the separately pinned private QR format.
    private static func publicLink(_ raw: String) -> Self? {
        guard raw.utf8.count <= 4096, let parts = URLComponents(string:raw),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.percentEncodedPath == "/", parts.query == nil,
              let fragment = parts.percentEncodedFragment, fragment.hasPrefix("pair=") else { return nil }
        let ticket = String(fragment.dropFirst(5))
        let origin = "https://" + host
        guard ticket.utf8.count == 43, isBase64URL(ticket),
              raw == origin + "/#pair=" + ticket, validPublicHost(host) else { return nil }
        return Self(origin:origin,pin:"",ticket:ticket)
    }
    static func validPublicHost(_ host: String) -> Bool {
        guard host.utf8.count <= 253 else { return false }
        let labels = host.split(separator:".",omittingEmptySubsequences:false)
        func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
        guard labels.count > 1, let domain = labels.last, domain.count >= 2,
              domain.utf8.allSatisfy(letter), !["local","localhost","internal"].contains(domain.lowercased()),
              labels.allSatisfy({ part in
                  (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-"
                    && part.utf8.allSatisfy { letter($0) || (48...57).contains($0) || $0 == 45 }
              }) else { return false }
        return true
    }

    var usesPublicTLS: Bool { pin.isEmpty }

    static func parse(_ text: String) -> OfficeInvitation? {
        let prefix = "agency://connect#"
        let raw = text.trimmed
        if raw.hasPrefix("https://") { return publicLink(raw) }
        guard raw.hasPrefix(prefix), raw.utf8.count <= 4096 else { return nil }
        let payload = String(raw.dropFirst(prefix.count))
        guard !payload.isEmpty, isBase64URL(payload) else { return nil }
        let base = payload.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        guard let bytes = Data(base64Encoded:base + String(repeating:"=",count:(4-base.count%4)%4)),
              let item = try? JSONDecoder().decode(Self.self, from:bytes),
              item.ticket.utf8.count == 43, isBase64URL(item.ticket),
              item.pin.utf8.count == 64, item.pin.allSatisfy(\.isHexDigit),
              let parts = URLComponents(string:item.origin), let host = parts.host, let port = parts.port,
              (1...65535).contains(port), item.origin == "https://\(host):\(port)" else { return nil }
        let octets = host.split(separator:".",omittingEmptySubsequences:false).compactMap { part -> UInt8? in
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            return byte
        }
        guard octets.count == 4, octets.map(String.init).joined(separator:".") == host,
              octets[0] == 10 || (octets[0] == 100 && (64...127).contains(octets[1])) ||
                  (octets[0] == 172 && (16...31).contains(octets[1])) ||
                  (octets[0] == 192 && octets[1] == 168) else { return nil }
        return item
    }

    func claim() async throws -> OfficeIdentity {
        struct Receipt: Decodable, Sendable { let token: String }
        guard !usesPublicTLS || Self.publicLink(origin + "/#pair=" + ticket) != nil else { throw StudioError.expired }
        let first = try OfficeIdentity(origin, token:ticket, pin:pin)
        let client = StudioAPI(first)
        let reply: Receipt = try await client.fetch("setup/claim",body:JSONEncoder().encode(["ticket":ticket]))
        guard reply.token.utf8.count >= 32, reply.token != ticket else { throw StudioError.expired }
        return try OfficeIdentity(origin,token:reply.token,pin:pin)
    }
}

@MainActor @Observable
final class OfficeLinks {
    struct Request: Identifiable {
        let id = UUID()
        let incoming: String?
    }
    var request: Request?
    func invite() { request = Request(incoming:nil) }
    func receive(_ link: String = "") { request = Request(incoming:link) }
    func handle(_ url: URL) -> Bool {
        guard OfficeInvitation.parse(url.absoluteString) != nil else { return false }
        if request == nil { receive(url.absoluteString) }
        return true
    }
}

struct OfficeLinkSheet: View {
    private struct Offer: Decodable, Sendable {
        let link, webLink: String?
        let expires: String
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(Studio.self) private var studio
    @Environment(\.studioInk) private var ink
    @State private var text: String
    @State private var name = "My device"
    @State private var network = ""
    @State private var link = ""
    @State private var expires: Date?
    @State private var image: CGImage?
    @State private var working = false
    @State private var issue: String?
    @State private var claimed: OfficeIdentity?
    @State private var confirm = false
    @State private var offerTask: Task<Void,Never>?
    private let receiving: Bool
    private var publicOrigin: String? {
        guard let identity = studio.api?.identity, identity.fingerprint.isEmpty, identity.origin.scheme == "https",
              identity.origin.port == nil, let host = identity.origin.host else { return nil }
        return OfficeInvitation.validPublicHost(host) ? "https://" + host : nil
    }

    init(_ request: OfficeLinks.Request) {
        _text = State(initialValue:request.incoming ?? "")
        receiving = request.incoming != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if receiving { incoming }
                else if studio.owner { outgoing }
                else { Text("Ask the office owner for an invitation.") }
                if working { ProgressView("Connecting…") }
                if let issue { Text(issue).foregroundStyle(ink.warning) }
            }
            .formStyle(.grouped)
            .navigationTitle(receiving ? "Connect an office" : "Link my device")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Close") { dismiss() }.disabled(working)
                }
            }
            .confirmationDialog("Connect to this office?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Connect and remember") { accept(remember:true) }
            } message: {
                Text("This switches to the office shown and remembers its pairing in Keychain. Your existing work stays in its original office.")
            }
        }
        .interactiveDismissDisabled(working)
        .onDisappear {
            offerTask?.cancel()
            claimed = nil
            link = ""
            text = ""
            image = nil
        }
        .onChange(of:studio.zone) {
            if !receiving || !working { dismiss() }
        }
        .onChange(of:text) { issue = nil }
    }

    @ViewBuilder private var incoming: some View {
        if claimed == nil {
            Section {
                SecureField("Paste an Agency invitation",text:$text).rawInput().privacySensitive().disabled(working)
            } footer: {
                Text("On your other device, choose Settings → Devices and access → Link my device. Use the same Wi-Fi or private VPN, or paste the one-use HTTPS link from your server.")
            }
        }
        if let invitation = OfficeInvitation.parse(text) {
            Section("Check the office") {
                Text(invitation.origin).font(.headline).textSelection(.enabled)
                if invitation.usesPublicTLS {
                    Text("Check that the address above matches the domain you set up. This one-use link gives this device owner access.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Security fingerprint").font(.subheadline.weight(.medium))
                    Text(invitation.pin).font(.footnote.monospaced()).textSelection(.enabled)
                    Text("Match this fingerprint with the one on your other device. Only connect to an office you trust.")
                        .foregroundStyle(.secondary)
                }
                if claimed == nil {
                    Button("Connect this device") { confirm = true }.disabled(working || studio.isValidating || studio.openingLocal)
                } else {
                    Button("Retry with Keychain") { accept(remember:true) }.disabled(working)
                    Button("Use for this session only") { accept(remember:false) }.disabled(working)
                }
            }
        } else if !text.trimmed.isEmpty {
            Text("Paste the complete Agency invitation or one-use HTTPS link.").foregroundStyle(ink.warning)
        }
    }

    @ViewBuilder private var outgoing: some View {
        if let expires, let invitation = OfficeInvitation.parse(link) {
            TimelineView(.periodic(from:.now,by:1)) { time in
                if time.date < expires {
                    VStack(alignment:.center,spacing:12) {
                        if let image {
                            Image(decorative:image,scale:1).interpolation(.none)
                                .resizable().scaledToFit().frame(maxWidth:228)
                                .padding(18).background(.white,in:.rect(cornerRadius:20)).privacySensitive()
                        }
                        Text(invitation.usesPublicTLS ? "Share this one-use link privately. Paste it into Agency on your other device." :
                            "Scan with your other device or share this one-use link privately.")
                            .frame(maxWidth:.infinity).multilineTextAlignment(.center)
                        HStack {
                            Text("Expires in")
                            Text(expires,style:.timer).monospacedDigit().fixedSize()
                        }.foregroundStyle(.secondary)
                        ShareLink(item:link) {
                            Label("Share invitation",systemImage:"square.and.arrow.up")
                        }.buttonStyle(.glassProminent).controlSize(.large)
                        Text(invitation.origin).font(.callout)
                        if !invitation.usesPublicTLS {
                            Text(invitation.pin).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                } else {
                    Button("Invitation expired. Create another") { self.expires = nil; link = ""; image = nil }
                }
            }
        } else {
            Section {
                TextField("Device name",text:$name).disabled(working)
                DisclosureGroup("Advanced") {
                    Picker("Network",selection:$network) {
                        Text(publicOrigin == nil ? "Automatic" : "This server’s HTTPS address").tag("")
                        Text("Wi-Fi or local network").tag("lan")
                        Text("Private VPN").tag("vpn")
                    }.disabled(working)
                }
                Text(publicOrigin != nil && network.isEmpty ?
                    "The invitation grants owner access to this office over HTTPS." :
                    "Gives this device owner access to your office. Connect both devices to the same Wi-Fi or private VPN.")
                Text("Keep Agency open on this host. The first device to use the link can change settings and read the office. The link expires in five minutes.")
                    .foregroundStyle(.secondary)
                Button("Create owner invitation",systemImage:"qrcode") { create() }
                    .disabled(working || name.trimmed.isEmpty || !studio.canSubmit)
            }
        }
    }

    private func create() {
        guard studio.owner, let api = studio.api, !working else { return }
        working = true
        issue = nil
        let zone = studio.zone
        offerTask = Task {
            defer { working = false }
            do {
                var request = ["name":name.trimmed]
                let usePublic = network.isEmpty && publicOrigin != nil
                if usePublic { request["network"] = "public" }
                else if !network.isEmpty { request["network"] = network }
                let result: Offer = try await api.fetch("setup/invite",body:JSONEncoder().encode(request))
                guard !Task.isCancelled, zone == studio.zone else { return }
                guard let value = usePublic ? result.webLink : result.link,
                      let target = OfficeInvitation.parse(value), target.usesPublicTLS == usePublic,
                      !usePublic || target.origin == publicOrigin,
                      let date = result.expires.instant, date > .now else {
                    throw StudioError.issue("Ask your office for a fresh invitation.")
                }
                link = value
                expires = min(date,Date.now.addingTimeInterval(300))
                if !usePublic, let filter = CIFilter(name:"CIQRCodeGenerator") {
                    filter.setValue(Data(value.utf8),forKey:"inputMessage")
                    filter.setValue("M",forKey:"inputCorrectionLevel")
                    if let qr = filter.outputImage {
                        image = CIContext().createCGImage(qr,from:qr.extent)
                    }
                }
            } catch {
                if !Task.isCancelled {
                    issue = "Couldn’t create a link. Check the selected network and try again."
                }
            }
        }
    }

    private func accept(remember:Bool) {
        guard let invitation = OfficeInvitation.parse(text), !working else { return }
        let zone = studio.zone
        working = true
        issue = nil
        offerTask = Task {
            defer { working = false }
            do {
                if claimed == nil { claimed = try await invitation.claim() }
                guard let claimed, !Task.isCancelled, studio.zone == zone else { return }
                await studio.connect(claimed, remember:remember)
                if studio.zone != zone && studio.api?.identity == claimed { dismiss(); return }
                issue = studio.notice?.text ?? "Couldn’t open this office. Check your connection."
                studio.notice = nil
            } catch {
                if !Task.isCancelled {
                    issue = invitation.usesPublicTLS
                        ? "Couldn’t verify this link. Check your server address and HTTPS certificate, then request a fresh invitation."
                        : "This invitation expired or couldn’t be verified. Check the network and request a new link."
                }
            }
        }
    }
}
