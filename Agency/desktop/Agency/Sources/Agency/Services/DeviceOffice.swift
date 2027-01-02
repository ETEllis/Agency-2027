import Foundation
import FoundationModels
import CryptoKit
import Network

#if os(iOS)
import Security

/// Starts a local, authenticated office on iPhone and iPad. Reopen the same
/// app-private database after suspension or a process restart. The address is
/// ephemeral and must never be restored as a remote pairing.
actor DeviceOffice {
    private static let shared = DeviceOffice()
    private var current: OfficeIdentity?

    static func startIfAvailable() async -> OfficeIdentity? { await shared.start() }
    static func isLocal(_ identity: OfficeIdentity) async -> Bool { await shared.current == identity }

    // A development launch can request a local boot check. It contains
    // readiness flags only. Production and ordinary launches never write it.
    nonisolated static func verifyLaunch(_ event: String) {
        guard ProcessInfo.processInfo.environment["AGENCY_VERIFY_START"] == "1",
              let dir=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first else {return}
        try? Data(event.utf8).write(to:dir.appendingPathComponent("agency-boot-check.txt"),options:.atomic)
    }

    private func start() -> OfficeIdentity? {
        if let current { return current }
        #if AGENCY_EMBEDDED
        Self.verifyLaunch("opening device office")
        struct Answer: Decodable { let origin, token: String }
        do {
            var directory = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("AgencyOffice",isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
                attributes:[.posixPermissions:0o700,.protectionKey:FileProtectionType.completeUntilFirstUserAuthentication])
            var attributes=URLResourceValues()
            attributes.isExcludedFromBackup=true
            try directory.setResourceValues(attributes)
            guard let secret=Self.protectedKey() else { Self.verifyLaunch("secure storage unavailable"); return nil }
            let reply=directory.path.withCString { path in
                secret.withCString { key in AgencyStart(path,key) }
            }
            guard let reply else { Self.verifyLaunch("office unavailable"); return nil }
            defer { AgencyRelease(reply) }
            let answer=try JSONDecoder().decode(Answer.self, from:Data(String(cString:reply).utf8))
            guard answer.origin.hasPrefix("http://127.0.0.1:"),answer.token.count>=32 else {return nil}
            let identity=try OfficeIdentity(answer.origin,token:answer.token)
            Self.verifyLaunch("device office started")
            current=identity
            return identity
        } catch { Self.verifyLaunch("device folder or identity unavailable"); return nil }
        #else
        return nil
        #endif
    }

    private static func protectedKey() -> String? {
        let item:[String:Any] = [
            kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:"xyz.etellis.agency.studio.device-office",
            kSecAttrAccount as String:"master",
            kSecAttrSynchronizable as String:false
        ]
        var result:CFTypeRef?
        let status=SecItemCopyMatching(item.merging([kSecReturnData as String:true]) { _,b in b } as CFDictionary,&result)
        if status==errSecSuccess,let data=result as? Data,data.count==32 {return data.base64EncodedString()}
        guard status==errSecItemNotFound else {return nil}
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else {return nil}
        let data=Data(bytes)
        let values:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        guard SecItemAdd(item.merging(values){_,b in b} as CFDictionary,nil)==errSecSuccess else {return nil}
        return data.base64EncodedString()
    }
}
#endif

/// A fresh key belongs only to the native office process we started. Never
/// publish this listener as a LAN service, persist its key, or relay a prompt
/// to Private Cloud Compute if the on-device model is unavailable.
@MainActor
final class AppleModelBridge {
    static var contextSize: Int { SystemLanguageModel.default.contextSize }
    struct Registration: Encodable, Sendable {
        let port: UInt16
        let key: String
        let context: Int
    }

    enum Availability: Equatable {
        case ready, preparing, disabled, unsupported, language, unavailable
        static var current: Self {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available: return model.supportsLocale() ? .ready : .language
            case .unavailable(.deviceNotEligible): return .unsupported
            case .unavailable(.appleIntelligenceNotEnabled): return .disabled
            case .unavailable(.modelNotReady): return .preparing
            case .unavailable: return .unavailable
            }
        }
        var explanation: String? {
            switch self {
            case .ready: nil
            case .preparing: "Apple Intelligence is still preparing its model."
            case .disabled: "You can also turn on Apple Intelligence in Settings to use Apple’s built-in model."
            case .language: "Apple Intelligence doesn’t support the current language."
            case .unsupported: "Apple’s built-in model isn’t supported on this device."
            case .unavailable: "Apple’s built-in model is unavailable right now."
            }
        }
    }

    struct Prompt: Decodable, Sendable {
        struct Message: Decodable, Sendable { let role, content: String }
        let model: String
        let messages: [Message]
        let max_tokens: Int?
        let temperature: Double?
        var valid: Bool {
            model == "apple-foundation" && messages.map(\.role) == ["system","user"]
                && !messages[1].content.trimmed.isEmpty && (max_tokens ?? 1) > 0
                && (0...2).contains(temperature ?? 0)
        }
    }
    struct Answer: Sendable {
        let text: String
        let input, output: Int
        var stream: Data {
            get throws {
                let packet: [String:Any] = [
                    "choices":[["delta":["content":text],"finish_reason":"stop"]],
                    "usage":["prompt_tokens":input,"completion_tokens":output]
                ]
                return Data("data: ".utf8) + (try JSONSerialization.data(withJSONObject:packet))
                    + Data("\n\ndata: [DONE]\n\n".utf8)
            }
        }
    }
    typealias Generate = @Sendable (Prompt, Data) async throws -> Answer
    private let generate: Generate
    private let queue = DispatchQueue(label:"agency.device.model",qos:.userInitiated)
    private var listener: NWListener?
    private var sockets: [UUID:NWConnection] = [:]
    private var jobs: [UUID:Task<Void,Never>] = [:]
    private var key: SymmetricKey?
    private var nonces = Set<String>()
    var running: Bool { listener?.port != nil && key != nil }

    init(generate: @escaping Generate = AppleModelBridge.generateResponse) {
        self.generate = generate
    }

    nonisolated static func generateResponse(_ request: Prompt, raw: Data) async throws -> Answer {
        let model = SystemLanguageModel.default
        guard model.isAvailable, request.valid else { throw Failure.unavailable }
        let system = request.messages[0].content
        let user = request.messages[1].content
        let session = LanguageModelSession(model:model,instructions:system)
        let options = GenerationOptions(temperature:request.temperature,
            maximumResponseTokens:request.max_tokens.map { min($0,model.contextSize) })
        try Task.checkCancellation()
        if let root = try JSONSerialization.jsonObject(with:raw) as? [String:Any],
           let format = root["response_format"] as? [String:Any],
           let object = format["json_schema"] as? [String:Any], let schema = object["schema"] as? [String:Any],
           let shape = try? JSONDecoder().decode(GenerationSchema.self,from:JSONSerialization.data(withJSONObject:schema)) {
            let result = try await session.respond(to:user,schema:shape,options:options)
            return Answer(text:result.content.jsonString,input:result.usage.input.totalTokenCount,
                          output:result.usage.output.totalTokenCount)
        }
        let result = try await session.respond(to:user,options:options)
        return Answer(text:result.content,input:result.usage.input.totalTokenCount,output:result.usage.output.totalTokenCount)
    }

    enum Failure: Error { case invalid, unavailable }
    nonisolated static func encoded(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    nonisolated private static func decoded(_ string: String) -> Data? {
        let base = string.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        guard let bytes = Data(base64Encoded:base + String(repeating:"=",count:(4 - base.count % 4) % 4)),
              encoded(bytes) == string else { return nil }
        return bytes
    }
    func start(context: Int) async throws -> Registration {
        stop()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host:.ipv4(.loopback),port:.any)
        parameters.requiredInterfaceType = .loopback
        let server = try NWListener(using:parameters)
        listener = server
        let secret = SymmetricKey(size:.bits256)
        key = secret
        let (events, sink) = AsyncThrowingStream<UInt16,Error>.makeStream()
        server.stateUpdateHandler = { [weak server, weak self] state in
            switch state {
            case .ready:
                if let port = server?.port?.rawValue { sink.yield(port); sink.finish() }
                else { sink.finish(throwing:Failure.unavailable) }
            case .failed, .cancelled:
                sink.finish(throwing:Failure.unavailable)
                Task { @MainActor [weak self, weak server] in
                    guard let self, self.listener === server else { return }
                    self.stop()
                }
            default: break
            }
        }
        server.newConnectionHandler = { [weak self, weak server] connection in
            Task { @MainActor in
                guard let self, let server, self.listener === server, let port = server.port?.rawValue,
                      case .hostPort(.ipv4(let address),_) = connection.endpoint,
                      address.rawValue == IPv4Address.loopback.rawValue, self.sockets.count < 8 else {
                    connection.cancel()
                    return
                }
                self.accept(connection,port:port)
            }
        }
        server.start(queue:queue)
        queue.asyncAfter(deadline:.now()+3) { sink.finish(throwing:Failure.unavailable) }
        do {
            for try await port in events {
                guard listener === server, !Task.isCancelled else { throw CancellationError() }
                return Registration(port:port,key:secret.withUnsafeBytes { Self.encoded(Data($0)) },context:context)
            }
            throw Failure.unavailable
        } catch {
            if listener === server { stop() }
            throw error
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        key = nil
        nonces.removeAll()
        for job in jobs.values { job.cancel() }
        for socket in sockets.values { socket.cancel() }
        jobs.removeAll()
        sockets.removeAll()
    }

    private func accept(_ socket: NWConnection, port: UInt16) {
        let id = UUID()
        sockets[id] = socket
        socket.start(queue:queue)
        jobs[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                socket.cancel()
                self.sockets[id] = nil
                self.jobs[id] = nil
            }
            let timer = Task {
                try await Task.sleep(for:.seconds(6))
                socket.cancel()
            }
            defer { timer.cancel() }
            do {
                let (auth, body) = try await Self.read(socket,port:port)
                timer.cancel()
                guard self.sockets[id] === socket, !Task.isCancelled, self.authenticate(auth,body:body) else {
                    await Self.reply(socket,status:"401 Unauthorized")
                    return
                }
                let request = try JSONDecoder().decode(Prompt.self,from:body)
                guard request.valid else { throw Failure.invalid }
                do {
                    let answer = try await self.generate(request,body)
                    try Task.checkCancellation()
                    await Self.reply(socket,status:"200 OK",body:try answer.stream)
                } catch {
                    if !Task.isCancelled { await Self.reply(socket,status:"503 Service Unavailable") }
                }
            } catch {
                if !Task.isCancelled { await Self.reply(socket,status:"400 Bad Request") }
            }
        }
    }

    private func authenticate(_ header: String, body: Data) -> Bool {
        guard let key, header.hasPrefix("Bearer ") else { return false }
        let fields = header.dropFirst(7).split(separator:".",omittingEmptySubsequences:false).map(String.init)
        guard fields.count == 2, Self.decoded(fields[0])?.count == 16,
              !nonces.contains(fields[0]), let mac = Self.decoded(fields[1]), mac.count == 32,
              HMAC<SHA256>.isValidAuthenticationCode(mac,authenticating:Data((fields[0] + "\n").utf8) + body,using:key)
        else { return false }
        nonces.insert(fields[0])
        return true
    }

    /// Exactly one bounded, non-chunked request per connection. The office
    /// sends a byte slice, so a Content-Length is always available.
    nonisolated private static func read(_ socket: NWConnection, port: UInt16) async throws -> (String,Data) {
        var bytes = Data()
        var bodyStart: Int?, size = 0, credential = ""
        while !Task.isCancelled {
            let piece: Data = try await withCheckedThrowingContinuation { result in
                socket.receive(minimumIncompleteLength:1,maximumLength:65_536) { chunk,_,_,error in
                    if let chunk, !chunk.isEmpty, error == nil { result.resume(returning:chunk) }
                    else { result.resume(throwing:Failure.invalid) }
                }
            }
            bytes.append(piece)
            if bodyStart == nil {
                guard let separator = bytes.range(of:Data("\r\n\r\n".utf8)) else {
                    if bytes.count > 8192 { throw Failure.invalid }
                    continue
                }
                guard separator.lowerBound <= 8192,
                      let header = String(data:bytes[..<separator.lowerBound],encoding:.ascii) else { throw Failure.invalid }
                let lines = header.components(separatedBy:"\r\n")
                guard lines.first == "POST /chat/completions HTTP/1.1" else { throw Failure.invalid }
                var fields = [String:String]()
                for line in lines.dropFirst() {
                    guard let i = line.firstIndex(of:":") else { throw Failure.invalid }
                    let field = line[..<i].lowercased()
                    guard field == field.trimmed, !field.isEmpty, fields[field] == nil else { throw Failure.invalid }
                    fields[field] = String(line[line.index(after:i)...]).trimmed
                }
                guard fields["host"] == "127.0.0.1:\(port)", fields["origin"] == nil,
                      fields["transfer-encoding"] == nil, fields["content-encoding"] == nil,
                      fields["content-type"] == "application/json",
                      let auth = fields["authorization"], let length = Int(fields["content-length"] ?? ""),
                      (1...1_048_576).contains(length) else { throw Failure.invalid }
                credential = auth
                size = length
                bodyStart = separator.upperBound
            }
            if let start = bodyStart, bytes.count >= start + size {
                guard bytes.count == start + size else { throw Failure.invalid }
                return (credential,Data(bytes[start...]))
            }
        }
        throw CancellationError()
    }

    nonisolated private static func reply(_ socket: NWConnection,status: String,body: Data = Data()) async {
        let header = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        await withCheckedContinuation { result in
            socket.send(content:Data(header.utf8) + body,completion:.contentProcessed { _ in result.resume() })
        }
    }
}

extension StudioAPI {
    func registerAppleModel(_ registration: AppleModelBridge.Registration?) async throws {
        guard identity.origin.scheme == "http", identity.origin.host == "127.0.0.1", identity.origin.port != nil else {
            throw AppleModelBridge.Failure.invalid
        }
        let body = try registration.map { try JSONEncoder().encode($0) } ?? Data("{}".utf8)
        var call = try request("setup/device-model",body:body)
        call.timeoutInterval = 5
        _ = try await data(call)
    }
}
