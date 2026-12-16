import Foundation
import Security

/// The signer's shared state (clients, permissions, pending requests, the
/// activity log, ...) in the Keychain instead of App Group UserDefaults.
///
/// Why: the signer runs inside the FIPS Node tunnel, a different app. The two
/// apps share no App Group (none can be made for this team), but a Keychain
/// access group needs no portal step: both apps' profiles allow
/// `<team>.*`. Clave FIPS, its NSE and the FIPS Node **tunnel** (not the FIPS
/// Node app) carry `<team>.dev.nostr.clavefips.shared`, where the nsec
/// already lives.
///
/// One generic-password item per key (service `dev.nostr.clavefips.kv`),
/// readable after first unlock, this device only, so the tunnel can sign
/// while the phone is locked. The API is the slice of `UserDefaults` the
/// app uses, so call sites read the same. Values are property-list types.
/// A process with a different default Keychain group (the tunnel) names the
/// group in its Info.plist (`ClaveKeychainGroup`) so writes land in the
/// shared one.
nonisolated final class SharedKV: @unchecked Sendable {
    static let service = "dev.nostr.clavefips.kv"

    /// The access group to write into: `ClaveKeychainGroup` in Info.plist,
    /// else the process's default group (Clave and its NSE: the shared one).
    static let accessGroup: String? = Bundle.main.object(forInfoDictionaryKey: "ClaveKeychainGroup") as? String

    private let service: String
    private let lock = NSLock()

    init(service: String = SharedKV.service) {
        self.service = service
    }

    // MARK: - Reads

    func object(forKey key: String) -> Any? {
        guard let raw = load(key),
              let box = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? [Any],
              let value = box.first else { return nil }
        return value
    }

    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }

    func bool(forKey key: String) -> Bool {
        switch object(forKey: key) {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        default: return false
        }
    }

    func integer(forKey key: String) -> Int { (object(forKey: key) as? NSNumber)?.intValue ?? 0 }
    func double(forKey key: String) -> Double { (object(forKey: key) as? NSNumber)?.doubleValue ?? 0 }

    // MARK: - Writes

    func set(_ value: Any?, forKey key: String) {
        guard let value else { removeObject(forKey: key); return }
        guard let raw = try? PropertyListSerialization.data(fromPropertyList: [value], format: .binary, options: 0) else {
            assertionFailure("SharedKV: \(key) is not a property-list value")
            return
        }
        lock.lock(); defer { lock.unlock() }
        let match = query(key)
        let st = SecItemUpdate(match as CFDictionary, [kSecValueData as String: raw] as CFDictionary)
        guard st == errSecItemNotFound else { return }
        var add = match
        add[kSecValueData as String] = raw
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let g = Self.accessGroup { add[kSecAttrAccessGroup as String] = g }
        SecItemAdd(add as CFDictionary, nil)
    }

    func set(_ value: Bool, forKey key: String) { set(NSNumber(value: value) as Any?, forKey: key) }
    func set(_ value: Int, forKey key: String) { set(NSNumber(value: value) as Any?, forKey: key) }
    func set(_ value: Double, forKey key: String) { set(NSNumber(value: value) as Any?, forKey: key) }

    func removeObject(forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        SecItemDelete(query(key) as CFDictionary)
    }

    // MARK: - Keychain

    private func query(_ key: String) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if let g = Self.accessGroup { q[kSecAttrAccessGroup as String] = g }
        return q
    }

    private func load(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
}

/// Cross-process "something changed" signals. Darwin notifications carry no
/// data and need no App Group: the data is in `SharedKV`.
nonisolated enum SharedSignal {
    /// The app queued a door reply (`FipsOutbox`): the tunnel delivers it.
    static let outbox = "dev.nostr.clavefips.outbox"
    /// The tunnel queued a request that needs a tap.
    static let pending = "dev.nostr.clavefips.pending"

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Calls `handler` on every post of `name` until the process ends.
    static func observe(_ name: String, _ handler: @escaping @Sendable () -> Void) {
        let box = Unmanaged.passRetained(HandlerBox(handler)).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), box,
            { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<HandlerBox>.fromOpaque(observer).takeUnretainedValue().handler()
            },
            name as CFString, nil, .deliverImmediately)
    }

    private final class HandlerBox: @unchecked Sendable {
        let handler: @Sendable () -> Void
        init(_ h: @escaping @Sendable () -> Void) { handler = h }
    }
}
