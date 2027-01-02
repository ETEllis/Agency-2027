import SwiftUI

// All clients consume the same account limits and generate the same
// deployment. The provider alone can confirm availability and the quote.
private struct HostingCatalog: Decodable, Sendable {
    struct Plan: Decodable, Identifiable, Sendable {
        let id, name, shape: String
        let regions: [String]
        let terms, estimate: String
        let limits, steps: [String]
        let cleanup, source: String
        let sources: [String]
        let consoleURL: String?
    }
    let version: Int
    let verified, currency: String
    let plans: [Plan]
}
private struct ConnectionStatus: Decodable, Sendable {
    struct Destination: Decodable, Sendable, Identifiable { let id, name, url: String }
    let connected: Bool
    let privateNetwork, detail: String
    let links: [Destination]
}
private struct InstallGuide: Decodable, Sendable {
    let script, consoleURL, cleanup: String
    let steps: [String]
}

struct HostingPage: View {
    @Environment(Studio.self) private var studio
    @State private var catalog: HostingCatalog?
    @State private var network: ConnectionStatus?
    @State private var selected: String?
    @State private var domain = ""
    @State private var arch = "amd64"
    @State private var guide: InstallGuide?
    @State private var issue: String?
    @State private var busy = false
    @State private var link: OfficeLinks.Request?
    @State private var revision = UUID()

    var body: some View {
        Form {
            if studio.owner {
                Section {
                    LabeledContent("Current office", value: studio.state.host)
                    Button("Link my device", systemImage: "qrcode") { link = .init(incoming: nil) }
                    Button("Join an office", systemImage: "link") { link = .init(incoming: "") }
                } footer: {
                    Text("A private link lets another device see this office. For work to continue, its computer and the chosen model must stay available.")
                }
                access
                servers
                if let issue {
                    Section {
                        Text(issue).foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }.disabled(busy)
                    }
                }
            } else { Text("Ask the owner to choose how this office runs while you’re away.") }
        }
        .formStyle(.grouped)
        .navigationTitle("Keep working while I’m away")
        .inlineTitle()
        .sheet(item: $link) { OfficeLinkSheet($0) }
        .task(id: studio.zone) { await load() }
        .onChange(of: domain) { invalidateGuide() }
        .onChange(of: arch) { invalidateGuide() }
    }

    @ViewBuilder private var access: some View {
        Section("Private network") {
            if let network {
                Label(network.connected ? network.privateNetwork : "Connect from anywhere",
                      systemImage: network.connected ? "lock.shield.fill" : "network")
                Text(network.detail).font(.subheadline).foregroundStyle(.secondary)
                ForEach(network.links) { item in
                    if let url = Self.destination(item.url) { Link(item.name, destination: url) }
                }
                Button("Check again", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(busy)
            } else if busy { ProgressView("Checking this device…") }
            else { Text("Connect your devices to the same network, then request a link.") }
        }
    }

    @ViewBuilder private var servers: some View {
        if let catalog {
            Section {
                Picker("Always-on office", selection: Binding(get: { selected ?? "" }, set: { id in
                    selected = id
                    domain = ""
                    arch = id == "oracle" ? "arm64" : "amd64"
                    invalidateGuide()
                })) {
                    Text("Choose a provider").tag("")
                    ForEach(catalog.plans) { plan in Text(plan.name).tag(plan.id) }
                }
                if let plan = catalog.plans.first(where: { $0.id == selected }) {
                    Text(plan.estimate).font(.body.weight(.medium))
                    Text(plan.terms).font(.subheadline).foregroundStyle(.secondary)
                    DisclosureGroup("Where it runs and what it costs") {
                        Text(plan.shape)
                        Text(plan.regions.joined(separator: " · "))
                        ForEach(plan.limits, id: \.self) { Text($0) }
                        ForEach(plan.sources, id: \.self) { text in
                            if let url = Self.destination(text) {
                                Link(url.host ?? text, destination: url).font(.footnote)
                            }
                        }
                        Text("Terms checked \(catalog.verified). Prices in \(catalog.currency).")
                    }
                    DisclosureGroup("Advanced") {
                        Picker("Processor", selection: $arch) {
                            Text("Intel or AMD").tag("amd64")
                            Text("Arm").tag("arm64")
                        }
                        TextField("Optional domain", text: $domain).rawInput()
                        Text("Leave blank to use a private network. Public access needs your own domain and HTTPS.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let guide {
                        ForEach(guide.steps, id: \.self) { step in Text(step) }
                        if plan.id != "vps", let url = Self.destination(guide.consoleURL) {
                            Link("Open \(plan.name)", destination: url)
                        }
                        ShareLink(item: guide.script) { Label("Share installation script", systemImage: "square.and.arrow.up") }
                        DisclosureGroup("Review installation script") {
                            Text(guide.script).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        DisclosureGroup("Stop and remove") { Text(guide.cleanup) }
                    } else {
                        Button(busy ? "Preparing…" : "Prepare installation", systemImage: "server.rack") {
                            Task { await prepare(plan) }
                        }.disabled(busy)
                    }
                }
            } header: { Text("Another computer can take over") }
            footer: { Text("Preparing the installation is free. Review the provider’s quote before creating anything. You’ll choose which work to hand off.") }
        }
    }

    static func destination(_ raw: String) -> URL? {
        guard let url = URL(string: raw), url.scheme == "https", let host = url.host,
              url.user == nil, url.password == nil, url.port == nil,
              ["tailscale.com", "www.wireguard.com", "docs.cloud.google.com", "cloud.google.com",
               "console.cloud.google.com", "cloud.oracle.com", "docs.oracle.com", "www.oracle.com",
               "docs.aws.amazon.com", "lightsail.aws.amazon.com", "caddyserver.com", "github.com"].contains(host)
        else { return nil }
        return url
    }

    private func invalidateGuide() {
        revision = UUID()
        guide = nil
        issue = nil
        busy = false
    }
    private func load() async {
        guard let api = studio.api, studio.owner else { return }
        invalidateGuide()
        let ticket = revision
        busy = true
        defer { if revision == ticket { busy = false } }
        do {
            let choices: HostingCatalog = try await api.fetch("hosting")
            guard !Task.isCancelled, revision == ticket else { return }
            catalog = choices
            let info: ConnectionStatus = try await api.fetch("setup/network")
            guard !Task.isCancelled, revision == ticket else { return }
            network = info
        } catch { if revision == ticket { issue = error.localizedDescription } }
    }
    private func prepare(_ plan: HostingCatalog.Plan) async {
        guard let api = studio.api, studio.owner else { return }
        invalidateGuide()
        let ticket = revision
        busy = true
        defer { if revision == ticket { busy = false } }
        do {
            let data = try JSONEncoder().encode(["provider": plan.id, "arch": arch, "domain": domain.trimmed])
            let result: InstallGuide = try await api.fetch("setup/host", body: data)
            guard !Task.isCancelled, revision == ticket else { return }
            guide = result
        } catch { if revision == ticket { issue = error.localizedDescription } }
    }
}
