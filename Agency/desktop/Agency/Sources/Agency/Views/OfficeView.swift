#if os(macOS)
import SwiftUI

struct OfficeView: View {
    @EnvironmentObject var connection: AgencyConnection
    @State private var selectedTab: Tab = .broadcasts

    enum Tab: String, CaseIterable {
        case broadcasts = "Broadcasts"
        case bulletin   = "Bulletin"
        case approvals  = "Approvals"
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(selectedTab: $selectedTab)
                .environmentObject(connection)
        } detail: {
            Group {
                switch selectedTab {
                case .broadcasts: BubbleListView()
                case .bulletin:   BulletinView()
                case .approvals:  ApprovalView()
                }
            }
            .environmentObject(connection)
        }
        .toolbar {
            ToolbarItem(placement: .status) {
                ConnectionBadge()
                    .environmentObject(connection)
            }
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var connection: AgencyConnection
    @Binding var selectedTab: OfficeView.Tab

    var body: some View {
        List(selection: $selectedTab) {
            Section("Office") {
                Label {
                    HStack {
                        Text("Broadcasts")
                        Spacer()
                        if !connection.broadcasts.isEmpty {
                            Text("\(connection.broadcasts.count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "bubble.left.and.bubble.right")
                }
                .tag(OfficeView.Tab.broadcasts)

                Label {
                    HStack {
                        Text("Bulletin")
                        Spacer()
                        if !connection.bulletins.isEmpty {
                            Text("\(connection.bulletins.count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "chart.bar.doc.horizontal")
                }
                .tag(OfficeView.Tab.bulletin)

                Label {
                    HStack {
                        Text("Approvals")
                        Spacer()
                        if !connection.approvals.isEmpty {
                            Text("\(connection.approvals.count)")
                                .foregroundStyle(.white)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.orange, in: Capsule())
                        }
                    }
                } icon: {
                    Image(systemName: "checkmark.shield")
                }
                .tag(OfficeView.Tab.approvals)
            }
        }
        .navigationSplitViewColumnWidth(200)
    }
}

// MARK: - Connection badge

struct ConnectionBadge: View {
    @EnvironmentObject var connection: AgencyConnection

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connection.isConnected ? Color.green : Color.red)
                .frame(width: 7, height: 7)
            Text(connection.isConnected ? "Connected" : "Offline")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct BubbleListView: View {
    @EnvironmentObject private var connection: AgencyConnection
    var body: some View {
        List(connection.broadcasts.reversed()) { item in
            VStack(alignment: .leading, spacing: 6) {
                Text(item.actorID).font(.headline)
                Text(item.message).textSelection(.enabled)
                Text(item.createdAt, style: .time).font(.caption).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if connection.broadcasts.isEmpty {
                ContentUnavailableView("Waiting for broadcasts", systemImage: "antenna.radiowaves.left.and.right",
                    description: Text(connection.connectionError ?? "Messages from the local office will appear here."))
            }
        }.navigationTitle("Local broadcasts")
    }
}

struct BulletinView: View {
    @EnvironmentObject private var connection: AgencyConnection
    var body: some View {
        List(connection.bulletins.reversed()) { item in
            VStack(alignment: .leading, spacing: 6) {
                Text(item.actorID + " · " + item.directive).font(.headline)
                Text(item.output).textSelection(.enabled)
                Text("\(item.provider) · \(item.modelID) · \(item.score, format: .percent)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if connection.bulletins.isEmpty { ContentUnavailableView("No reports yet", systemImage: "doc.text") }
        }.navigationTitle("Local bulletin")
    }
}

struct ApprovalView: View {
    @EnvironmentObject private var connection: AgencyConnection
    var body: some View {
        List(connection.approvals) { item in
            VStack(alignment: .leading, spacing: 8) {
                Text(item.actorID + " · " + item.actionType).font(.headline)
                Text(item.target).textSelection(.enabled)
                Text([item.gistVerdict, item.gistRisk, item.gistReason].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Deny", role: .destructive) { connection.sendVote(proposalID: item.proposalID, approved: false) }
                    Button("Approve") { connection.sendVote(proposalID: item.proposalID, approved: true) }
                }.buttonStyle(.bordered).disabled(!connection.isConnected)
            }
        }.overlay {
            if connection.approvals.isEmpty { ContentUnavailableView("No pending votes", systemImage: "checkmark.shield") }
        }.navigationTitle("Local approvals")
    }
}
#endif
