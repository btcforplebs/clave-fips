import Foundation

/// Where a NIP-46 response goes when its request came in over FIPS, not a relay.
///
/// A request that arrives through the app's FIPS door is handled with
/// `responseRelayUrl == FipsResponseRoute.doorURL`. LightSigner then hands the
/// signed kind:24133 response to `deliver` (set by the app's door at start)
/// instead of opening a relay. The NSE never sets it: with no door, delivery
/// fails and no relay is ever dialed for a door URL.
nonisolated enum FipsResponseRoute {
    /// Stands in for a relay URL on door requests and their queued approvals.
    static let doorURL = "fips-door://local"

    static func isDoor(_ url: String?) -> Bool { url == doorURL }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _deliver: (@Sendable ([String: Any]) async -> Bool)?

    /// Set once by the app when its FIPS door starts.
    static func setDeliver(_ f: (@Sendable ([String: Any]) async -> Bool)?) {
        lock.lock(); defer { lock.unlock() }
        _deliver = f
    }

    /// Hands a response event to the door. False when no door is running.
    static func deliver(_ event: [String: Any]) async -> Bool {
        lock.lock()
        let f = _deliver
        lock.unlock()
        guard let f else { return false }
        return await f(event)
    }
}
