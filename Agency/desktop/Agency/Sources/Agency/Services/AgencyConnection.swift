#if os(macOS)
import Foundation
import Network
import Combine

/// Manages the Unix socket connection to the Agency IPC server.
/// Publishes decoded events as async streams. Thread-safe.
@MainActor
final class AgencyConnection: ObservableObject {

    @Published var broadcasts: [BroadcastMessage] = []
    @Published var approvals: [ApprovalItem] = []
    @Published var bulletins: [BulletinEntry] = []
    @Published var isConnected: Bool = false
    @Published var connectionError: String? = nil

    private let orgID: String
    private let socketPath: String
    private var connection: NWConnection?
    private var readBuffer = Data()
    private var backoff: Task<Void, Never>?
    private var generation = UUID()

    private static let decoder = JSONDecoder()

    init(orgID: String = "default", baseDir: String? = nil) {
        self.orgID = orgID
        let dir = baseDir ?? FileManager.default.currentDirectoryPath
        self.socketPath = "\(dir)/.agency/ipc-\(orgID).sock"
    }

    // MARK: - Connection lifecycle

    func connect() {
        disconnect()
        let session = generation
        connectionError = nil
        let endpoint = NWEndpoint.unix(path: socketPath)
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let conn = NWConnection(to: endpoint, using: params)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard self?.generation == session else { return }
                self?.handleStateChange(state)
            }
        }
        conn.start(queue: .global(qos: .userInitiated))
    }

    func disconnect() {
        generation = UUID()
        backoff?.cancel()
        backoff = nil
        readBuffer.removeAll()
        connection?.cancel()
        connection = nil
        isConnected = false
    }

    func sendVote(proposalID: String, approved: Bool) {
        guard isConnected else { return }
        let vote = IPCVote(proposalId: proposalID, approved: approved)
        send(.vote, payload: vote, remove: proposalID)
    }

    // MARK: - Private

    private func handleStateChange(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isConnected = true
            sendHandshake()
            receiveLoop()
        case .failed(let err):
            isConnected = false
            connectionError = err.localizedDescription
            scheduleReconnect()
        case .cancelled:
            isConnected = false
        default:
            break
        }
    }

    private func sendHandshake() {
        let hs = IPCHandshake(orgId: orgID, clientType: "desktop")
        send(.handshake, payload: hs)
    }

    private func send<Value: Encodable>(_ kind: IPCMessageType, payload: Value, remove: String? = nil) {
        guard let conn = connection else { return }
        let session = generation
        do {
            let bytes = try IPCMessage.line(kind, payload: payload)
            conn.send(content: bytes, completion: .contentProcessed { [weak self] error in
                Task { @MainActor in
                    guard let self, self.generation == session else { return }
                    if let error { self.connectionError = error.localizedDescription }
                    else if let remove { self.approvals.removeAll { $0.proposalID == remove } }
                }
            })
        } catch { connectionError = error.localizedDescription }
    }

    private func receiveLoop() {
        let session = generation
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, self.generation == session else { return }
                if let data {
                    self.readBuffer.append(data)
                    self.drainBuffer()
                }
                if let error { self.connectionError = error.localizedDescription }
                if error != nil || isComplete || self.readBuffer.count > 1024 * 1024 {
                    self.isConnected = false
                    self.scheduleReconnect()
                } else { self.receiveLoop() }
            }
        }
    }

    private func drainBuffer() {
        while let newlineRange = readBuffer.range(of: Data([0x0A])) {
            let lineData = readBuffer[readBuffer.startIndex..<newlineRange.lowerBound]
            readBuffer.removeSubrange(readBuffer.startIndex...newlineRange.lowerBound)
            handleLine(lineData)
        }
    }

    private func handleLine(_ data: Data) {
        guard let msg = try? Self.decoder.decode(IPCMessage.self, from: data) else { return }


        switch msg.type {
        case .broadcast:
            if let p = try? Self.decoder.decode(IPCPayload<IPCBroadcastPayload>.self, from: data).payload {
                let bm = BroadcastMessage(
                    actorID: p.actorId,
                    message: p.message,
                    createdAt: Date(timeIntervalSince1970: Double(p.createdAt) / 1000)
                )
                broadcasts.append(bm)
                if broadcasts.count > 200 { broadcasts.removeFirst(50) }
            }

        case .approval:
            if let p = try? Self.decoder.decode(IPCPayload<IPCApprovalPayload>.self, from: data).payload {
                let item = ApprovalItem(
                    proposalID: p.proposalId,
                    actorID: p.actorId,
                    actionType: p.actionType,
                    target: p.target,
                    gistVerdict: p.gistVerdict, gistRisk: p.gistRisk, gistReason: p.gistReason,
                    createdAt: Date(timeIntervalSince1970: Double(p.createdAt) / 1000)
                )
                // Deduplicate.
                if !approvals.contains(where: { $0.proposalID == item.proposalID }) {
                    approvals.append(item)
                }
            }

        case .bulletin:
            if let p = try? Self.decoder.decode(IPCPayload<IPCBulletinPayload>.self, from: data).payload {
                let entry = BulletinEntry(
                    actorID: p.actorId,
                    directive: p.directive,
                    output: p.output,
                    score: p.score,
                    provider: p.provider,
                    modelID: p.modelId,
                    createdAt: Date(timeIntervalSince1970: Double(p.createdAt) / 1000)
                )
                bulletins.append(entry)
                if bulletins.count > 500 { bulletins.removeFirst(100) }
            }

        case .pong:
            break // heartbeat acknowledged

        default:
            break
        }
    }

    private func scheduleReconnect() {
        backoff?.cancel()
        backoff = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }
}
#endif
