#if os(iOS)
import Foundation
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
