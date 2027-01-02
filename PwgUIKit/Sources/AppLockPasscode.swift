//
//  AppLockPasscode.swift
//  PwgUIKit
//
//  Created by Eddy Lelièvre-Berna on 02/01/2027.
//  © 2027 Pigolabs
//

import Foundation
import PwgKit
import Security

/// Stores the App Lock passcode in the Keychain.
/// - The access group is the App Group, which iOS accepts as a Keychain access group,
///   so that the share extension can verify the passcode too.
/// - The passcode is accessible after the first unlock of the device, is not synchronised with iCloud,
///   and is only transferred to another device with an encrypted backup or a direct transfer.
public enum AppLockPasscode {

    public enum State: Equatable, Sendable {
        /// The Keychain replied that there is no passcode
        case notSet
        case stored(String)
        /// The Keychain could not be read, e.g. before the first unlock of the device.
        /// A passcode may exist ► this state must never disable the App Lock.
        case unavailable(OSStatus)
    }

    private static let logger = PwgLogger(subsystem: "org.piwigo.uiKit", category: String(describing: AppLockPasscode.self))
    private static let legacyKey = "appLockKey"


    // MARK: - Passcode
    /// Current state, after having moved to the Keychain the passcode stored by a previous version, if any.
    /// The app and the share extension both perform that move because either may be launched first.
    public static var state: State {
        if let legacyPasscode = migrateLegacyPasscode() {
            return .stored(legacyPasscode)
        }
        return read()
    }

    public static var isSet: Bool {
        if case .stored = state { return true }
        return false
    }

    /// Returns false when the passcode is wrong, but also when it is unknown.
    public static func matches(_ passcode: String) -> Bool {
        return state == .stored(passcode)
    }

    /// Returns false when the passcode could not be stored.
    public static func store(_ passcode: String) -> Bool {
        guard save(passcode) else { return false }
        // A passcode left by a previous version would replace the new one
        UserDefaults.dataSuite.removeObject(forKey: legacyKey)
        return true
    }

    /// Keychain items survive the deletion of the app, unlike the settings:
    /// forgets the passcode of a previous installation.
    public static func deleteIfLeftByPreviousInstallation() {
        /// The Keychain is read first: when it is readable, the device was unlocked
        /// and the absence of settings is not due to data protection.
        guard case .stored = state,
              UserDefaults.dataSuite.object(forKey: "isAppLockActive") == nil
        else { return }
        let status = SecItemDelete(baseQuery as CFDictionary)
        if status == errSecSuccess {
            logger.notice("Passcode of a previous installation deleted")
        } else {
            logger.error("Could not delete the passcode of a previous installation (OSStatus \(status))")
        }
    }


    // MARK: - Keychain
    private static var baseQuery: [String : Any] {
        return [kSecClass as String           : kSecClassGenericPassword,
                kSecAttrService as String     : "AppLock",
                kSecAttrAccount as String     : "passcode",
                kSecAttrAccessGroup as String : UserDefaults.appGroup]
    }

    private static func read() -> State {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  let passcode = String(data: data, encoding: .utf8)
            else { return .unavailable(errSecDecode) }
            return .stored(passcode)
        case errSecItemNotFound:
            return .notSet
        default:
            logger.error("Could not read the passcode (OSStatus \(status))")
            return .unavailable(status)
        }
    }

    private static func save(_ passcode: String) -> Bool {
        let attributes: [String : Any] = [kSecValueData as String      : Data(passcode.utf8),
                                          kSecAttrAccessible as String : kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let query = baseQuery.merging(attributes) { _, new in new }
            status = SecItemAdd(query as CFDictionary, nil)
        }
        if status != errSecSuccess {
            logger.error("Could not store the passcode (OSStatus \(status))")
        }
        return status == errSecSuccess
    }


    // MARK: - Migration
    /// Before version 4.6, the passcode was stored with a reversible encoding in the shared UserDefaults.
    /// Returns that passcode, if any, and only deletes it once it can be read from the Keychain.
    private static func migrateLegacyPasscode() -> String? {
        guard let key = UserDefaults.dataSuite.string(forKey: legacyKey), key.isEmpty == false
        else { return nil }

        guard let passcode = decodeLegacyKey(key) else {
            // Unusable value
            logger.error("Passcode of a previous version not decodable")
            UserDefaults.dataSuite.removeObject(forKey: legacyKey)
            return nil
        }
        if save(passcode), read() == .stored(passcode) {
            UserDefaults.dataSuite.removeObject(forKey: legacyKey)
            logger.notice("Passcode moved to the Keychain")
        }
        return passcode
    }

    private static func decodeLegacyKey(_ key: String) -> String? {
        guard let encoded = Int64(key, radix: 23) else { return nil }
        let value = (encoded - 3141592657) / 7777 - 2323
        guard (0...999_999).contains(value) else { return nil }
        let digits = String(value)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }
}
