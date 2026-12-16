import Foundation
import LocalAuthentication
import Security

public enum KeychainError: LocalizedError, Sendable {
    case encodingFailed
    case unexpectedStatus(OSStatus)
    case storageFailed(String)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "无法编码凭据数据"
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "钥匙串操作失败 (\(status)): \(message)"
            }
            return "钥匙串操作失败 (\(status))"
        case .storageFailed(let detail):
            return "凭据存储失败：\(detail)"
        }
    }
}

public enum KeychainStore {
    private static let service = SharedConstants.appBundleID
    private static let lock = NSLock()
    private static var testMemoryStore: [String: String] = [:]

    private static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        let procName = ProcessInfo.processInfo.processName.lowercased()
        return env["XCTestConfigurationFilePath"] != nil
            || procName.contains("xctest")
            || procName.contains("swiftpm-testing")
    }

    private static var credentialsDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MailPulse", isDirectory: true)
    }

    private static var credentialsFileURL: URL {
        credentialsDirectoryURL.appendingPathComponent(".credentials.json")
    }

    public static func saveSecret(_ secret: String, account: String) throws {
        guard !account.isEmpty else {
            throw KeychainError.encodingFailed
        }

        lock.lock()
        defer { lock.unlock() }

        if isRunningTests {
            testMemoryStore[account] = secret
            return
        }

        do {
            try ensureProtectedDirectory()
            var secrets = loadCredentialsFileLocked()
            secrets[account] = secret
            try writeCredentialsFileLocked(secrets)
        } catch {
            throw KeychainError.storageFailed(error.localizedDescription)
        }

        // Best-effort non-interactive Keychain mirror; never fail on ad-hoc CDHash ACL mismatch.
        bestEffortKeychainSave(secret, account: account)
    }

    public static func loadSecret(account: String) -> String? {
        guard !account.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }

        if isRunningTests {
            return testMemoryStore[account]
        }

        let secrets = loadCredentialsFileLocked()
        if let value = secrets[account] {
            return value
        }

        return nonInteractiveKeychainLoad(account: account)
    }

    public static func deleteSecret(account: String) {
        guard !account.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        if isRunningTests {
            testMemoryStore.removeValue(forKey: account)
            return
        }

        var secrets = loadCredentialsFileLocked()
        if secrets.removeValue(forKey: account) != nil {
            try? ensureProtectedDirectory()
            try? writeCredentialsFileLocked(secrets)
        }

        nonInteractiveKeychainDelete(account: account)
    }

    // MARK: - Protected File Helpers (0o700 dir / 0o600 file)

    private static func ensureProtectedDirectory() throws {
        let dirPath = credentialsDirectoryURL.path
        if !FileManager.default.fileExists(atPath: dirPath) {
            try FileManager.default.createDirectory(
                at: credentialsDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dirPath)
    }

    private static func loadCredentialsFileLocked() -> [String: String] {
        let url = credentialsFileURL
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private static func writeCredentialsFileLocked(_ secrets: [String: String]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(secrets)
        let url = credentialsFileURL
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: - Non-Interactive Keychain Fallback

    private static func nonInteractiveContext() -> LAContext {
        let context = LAContext()
        context.interactionNotAllowed = true
        return context
    }

    private static func bestEffortKeychainSave(_ secret: String, account: String) {
        guard let data = secret.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationContext as String: nonInteractiveContext()
        ]

        let existingStatus = SecItemCopyMatching(query as CFDictionary, nil)
        if existingStatus == errSecSuccess {
            _ = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        } else if existingStatus == errSecItemNotFound {
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
            ]
            _ = SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func nonInteractiveKeychainLoad(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: nonInteractiveContext()
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func nonInteractiveKeychainDelete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationContext as String: nonInteractiveContext()
        ]
        SecItemDelete(query as CFDictionary)
    }
}
