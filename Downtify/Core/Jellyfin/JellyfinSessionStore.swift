import Foundation
import Security

@MainActor
public final class JellyfinSessionStore: ObservableObject {
    public static let shared = JellyfinSessionStore()

    private static let serviceName = "com.calebwickham.downtify"
    private static let sessionAccount = "jellyfin_server_session"

    @Published public private(set) var session: JellyfinSession?

    private init() {
        self.session = Self.loadSessionFromKeychain()
    }

    public func save(session: JellyfinSession) {
        Self.saveSessionToKeychain(session)
        self.session = session
    }

    public func clear() {
        Self.deleteSessionFromKeychain()
        self.session = nil
    }

    // MARK: - Keychain

    private static func saveSessionToKeychain(_ session: JellyfinSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        deleteSessionFromKeychain()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: sessionAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func loadSessionFromKeychain() -> JellyfinSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: sessionAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(JellyfinSession.self, from: data)
    }

    private static func deleteSessionFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: sessionAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
