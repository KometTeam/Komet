#if !KOMET_APPSTORE
// Komet — Copyright (C) 2026 inukaasith. GPL-3.0, see LICENSE.
// Ported from TwinDesk ios/TwinDesk/Core/Signer.swift (SignerVault).
import CryptoKit
import Foundation
import Security

enum KometSignerVault {
    private static let service = "ru.komet.app.ios-signer"
    private static let stateAccount = "state"

    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }

    private static func read(_ account: String) -> Data? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    @discardableResult
    private static func write(_ account: String, _ data: Data) -> Bool {
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(item(account) as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var added = item(account)
        for (key, value) in attributes { added[key] = value }
        return SecItemAdd(added as CFDictionary, nil) == errSecSuccess
    }

    private static func remove(_ account: String) {
        SecItemDelete(item(account) as CFDictionary)
    }

    static var state: [String: String] {
        guard let data = read(stateAccount) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    static func save(state: [String: String]) {
        guard !state.isEmpty, let data = try? JSONEncoder().encode(state) else { return }
        write(stateAccount, data)
    }

    static var installedByComputer: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "KometInstalledBy") as? String) == "Komet"
    }

    static var facts: (email: String, until: Double, signedIn: Bool) {
        let state = self.state
        let until = Double(state["xcode_token_expiry"] ?? "") ?? 0
        let signedIn = !(state["xcode_token"] ?? "").isEmpty && until > Date().timeIntervalSince1970 * 1000
        return (state["email"] ?? "", until, signedIn)
    }

    static func signOut(everything: Bool) {
        if everything {
            remove(stateAccount)
            return
        }
        var state = self.state
        for key in ["xcode_token", "xcode_token_expiry", "xcode_token_duration", "adsid"] {
            state[key] = nil
        }
        if state.isEmpty {
            remove(stateAccount)
        } else {
            save(state: state)
        }
    }
}
#endif
