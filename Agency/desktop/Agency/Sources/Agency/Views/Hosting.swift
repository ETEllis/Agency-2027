import SwiftUI

private struct HostingCatalog: Decodable, Sendable {
    struct Plan: Decodable, Identifiable, Sendable {
        let id, name, shape: String
        let regions: [String]
        let terms, estimate: String
        let limits, steps: [String]
        let cleanup, source: String
        let sources: [String]
    }
    let version: Int
    let verified, currency: String
    let plans: [Plan]
}

struct HostingPage: View {
    @Environment(Studio.self) private var studio
    @State private var catalog: HostingCatalog?
    @State private var issue: String?
    var body: some View {
        Form {
            Section("Current host") {
                LabeledContent("Office",value:studio.state.host)
                Text("Pair a reachable host to keep working when another device sleeps. Check capacity, network access, account eligibility and the removal steps before provisioning. This guide does not create resources.")
            }
            if let catalog {
                Text("Catalog reviewed " + catalog.verified + " · " + catalog.currency).font(.caption)
                ForEach(catalog.plans) { plan in
                    Section(plan.name) {
                        Text(plan.shape)
                        Text(plan.terms)
                        Text(plan.estimate).fontWeight(.medium)
                        DisclosureGroup("Capacity and limits") {
                            Text(plan.regions.joined(separator:", "))
                            ForEach(plan.limits,id:\.self) { Text($0) }
                        }
                        DisclosureGroup("Prepare the host") {
                            ForEach(Array(plan.steps.enumerated()),id:\.offset) { i,step in
                                Text("\(i+1). \(step)")
                            }
                            Text("deploy/studio/agency-host plan " + plan.id).font(.body.monospaced()).textSelection(.enabled)
                        }
                        DisclosureGroup("Remove resources") { Text(plan.cleanup) }
                        ForEach(Array(Set(plan.sources + [plan.source])).sorted(),id:\.self) { source in
                            if let url = URL(string:source), url.scheme == "https", let host = url.host {
                                Link(host,destination:url)
                            }
                        }
                    }
                }
            } else if let issue { Text(issue) }
            else { ProgressView("Retrieving host options…") }
        }.formStyle(.grouped).navigationTitle("Host options").inlineTitle()
            .task {
                do { catalog = try await studio.api?.fetch("hosting") }
                catch { issue = error.localizedDescription }
            }
    }
}
