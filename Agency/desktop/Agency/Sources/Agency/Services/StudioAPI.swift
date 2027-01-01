import CryptoKit
import Foundation
import Security

enum StudioError: LocalizedError, Equatable {
    case issue(String)
    case server(Int, String)
    case expired

    var errorDescription: String? {
        switch self {
        case .issue(let message), .server(_,let message): message
        case .expired: "Your device token is no longer valid. Pair again with this office."
        }
    }
}

/// Pairing is limited to an exact origin. We never attach credentials to a
/// link, redirect, or arbitrary URL supplied by an event or a model.
struct OfficeIdentity: Codable, Sendable, Equatable {
    let origin: URL
    let token: String
    let fingerprint: String

    init(_ address: String, token: String, pin: String = "") throws {
        guard let c = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = c.host?.lowercased(), !host.isEmpty, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, c.path == "" || c.path == "/",
              c.port.map({ (1...65535).contains($0) }) ?? true, let url = c.url
        else { throw StudioError.issue("Use the office origin without a path, password or query.") }
        let loopback = ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host)
        guard c.scheme == "https" || (loopback && c.scheme == "http") else {
            throw StudioError.issue("Remote offices require HTTPS. Use the secure address from the host.")
        }
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.allSatisfy({ 33...126 ~= $0 }) else {
            throw StudioError.issue("Enter a device token from the office owner.")
        }
        let hex = pin.lowercased().filter { !($0 == ":" || $0.isWhitespace) }
        guard hex.isEmpty || (c.scheme == "https" && hex.count == 64 && hex.allSatisfy(\.isHexDigit)) else {
            throw StudioError.issue("The certificate fingerprint must have 64 hexadecimal digits and use HTTPS.")
        }
        self.origin = url
        self.token = clean
        self.fingerprint = hex
    }

    static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static let service = "xyz.etellis.agency.studio.credentials"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "active-device", kSecAttrSynchronizable as String: false]
    }
    func save() throws {
        let data = try JSONEncoder().encode(self)
        let values: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        var result = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(Self.query.merging(values) { _,v in v } as CFDictionary, nil)
        }
        guard result == errSecSuccess else {
            throw StudioError.issue("Couldn’t save this pairing in Keychain. Reconnect with Remember turned off.")
        }
    }
    static func load() -> OfficeIdentity? {
        var options = query
        options[kSecReturnData as String] = true
        options[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(options as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let saved = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return try? OfficeIdentity(saved.origin.absoluteString, token: saved.token, pin: saved.fingerprint)
    }
    static func erase() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StudioError.issue("Unlock Keychain to remove the saved pairing.")
        }
    }
}

final class TransportPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    let identity: OfficeIdentity
    init(identity: OfficeIdentity) { self.identity = identity }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let protection = challenge.protectionSpace
        guard protection.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        guard !identity.fingerprint.isEmpty else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard identity.origin.host()?.lowercased() == protection.host.lowercased(),
              (identity.origin.port ?? 443) == protection.port,
              let trust = protection.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              OfficeIdentity.hash(SecCertificateCopyData(leaf) as Data) == identity.fingerprint,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

final class StudioAPI: Sendable {
    let identity: OfficeIdentity
    let session: URLSession

    init(_ identity: OfficeIdentity, configuration: URLSessionConfiguration = .ephemeral) {
        self.identity = identity
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: TransportPolicy(identity: identity), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    func request(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        let url = identity.origin.appending(path: "api").appending(path: path)
        guard !path.contains(".."), !path.hasPrefix("/"), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.host == identity.origin.host() else { throw StudioError.issue("Invalid office endpoint.") }
        if !query.isEmpty { parts.queryItems = query }
        guard let target = parts.url else { throw StudioError.issue("Invalid office address.") }
        var request = URLRequest(url: target)
        request.setValue("Bearer " + identity.token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    struct ServerProblem: Decodable { let error: String }

    func data(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StudioError.issue("Unexpected office response.") }
        guard http.statusCode != 401 else { throw StudioError.expired }
        guard 200...299 ~= http.statusCode || (http.statusCode == 304 && request.httpMethod == "GET") else {
            let detail = try? JSONDecoder().decode(ServerProblem.self, from: bytes)
            throw StudioError.server(http.statusCode, detail?.error ?? "Office returned HTTP \(http.statusCode).")
        }
        return (bytes, http)
    }

    func fetch<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> T {
        let (raw, _) = try await data(request(path, query: query, body: body))
        return try JSONDecoder().decode(T.self, from: raw)
    }

    func state(etag: String?) async throws -> (OfficeState,String?)? {
        var req = try request("state")
        if let etag { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        req.timeoutInterval = 12
        let (raw, http) = try await data(req)
        guard http.statusCode != 304 else { return nil }
        let state = try JSONDecoder().decode(OfficeState.self, from: raw)
        guard state.version == 1 else { throw StudioError.issue("This client requires Agency protocol version 1.") }
        return (state, http.value(forHTTPHeaderField: "ETag"))
    }

    func send(_ action: OfficeAction, key: String = UUID().uuidString) async throws -> OfficeReply {
        var req = try request("action", body: JSONEncoder().encode(action))
        req.setValue(key, forHTTPHeaderField: "Idempotency-Key")
        if action.action == "test" { req.timeoutInterval = 245 }
        let (raw, _) = try await data(req)
        return try JSONDecoder().decode(OfficeReply.self, from: raw)
    }

    func artifact(_ file: Artifact) async throws -> Data {
        guard file.id.utf8.allSatisfy({ ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122)
            || ($0 >= 48 && $0 <= 57) || [45,46,95].contains($0) }), !file.id.isEmpty else {
            throw StudioError.issue("Unexpected artifact ID.")
        }
        var req = try request("artifacts/" + file.id)
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        let (bytes, _) = try await data(req)
        guard bytes.count == file.size, OfficeIdentity.hash(bytes) == file.sha256.lowercased() else {
            throw StudioError.issue("The artifact did not match its recorded size and digest. Refresh the office.")
        }
        return bytes
    }
}
