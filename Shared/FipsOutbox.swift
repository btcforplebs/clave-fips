import Foundation

/// Door replies signed outside the door's process.
///
/// The door runs in the FIPS Node tunnel. A request that needed a tap is
/// signed later by the Clave app (ApprovalSheet), which has no door: it puts
/// the signed kind:24133 reply here and signals the tunnel, and the tunnel's
/// door hands it to the client that proved it (or holds it for a reconnect).
/// Replies older than `ttl` are dropped unread: the client gave up by then.
nonisolated enum FipsOutbox {
    static let key = "fipsDoorOutbox"
    static let ttl: TimeInterval = 120
    static let maxQueued = 64

    private struct Entry: Codable {
        let at: Double
        let event: Data
    }

    /// App side: queue `event` for the tunnel's door. False when it can't be encoded.
    @discardableResult
    static func post(_ event: [String: Any], now: Date = Date()) -> Bool {
        guard JSONSerialization.isValidJSONObject(event),
              let raw = try? JSONSerialization.data(withJSONObject: event) else { return false }
        // Read-change-write under the storage lock, so a drain in the tunnel
        // can't land between the read and the write (audit round 2, N3).
        SharedStorage.locked {
            var list = load().filter { now.timeIntervalSince1970 - $0.at < ttl }
            list.append(Entry(at: now.timeIntervalSince1970, event: raw))
            save(Array(list.suffix(maxQueued)))
        }
        SharedSignal.post(SharedSignal.outbox)
        return true
    }

    /// Tunnel side: take every queued reply still in time.
    static func drain(now: Date = Date()) -> [[String: Any]] {
        // Load and clear in one step under the storage lock: a reply the app
        // posts in between would otherwise be cleared unread (audit round 2, N3).
        let list: [Entry] = SharedStorage.locked {
            let list = load()
            if !list.isEmpty { SharedConstants.sharedDefaults.removeObject(forKey: key) }
            return list
        }
        guard !list.isEmpty else { return [] }
        return list
            .filter { now.timeIntervalSince1970 - $0.at < ttl }
            .compactMap { (try? JSONSerialization.jsonObject(with: $0.event)) as? [String: Any] }
    }

    private static func load() -> [Entry] {
        guard let d = SharedConstants.sharedDefaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: d)) ?? []
    }

    private static func save(_ list: [Entry]) {
        guard let d = try? JSONEncoder().encode(list) else { return }
        SharedConstants.sharedDefaults.set(d, forKey: key)
    }
}
