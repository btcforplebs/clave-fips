import Foundation

/// What Meshign shows about the phone's FIPS node: is it up, which key it
/// runs under, and which mesh peers it is linked to right now.
///
/// The real source is the FIPS Node tunnel (see docs/FIPS_STATUS_CONTRACT.md).
/// Until that is wired, the Settings screens read `MockFipsStatusSource`.
struct FipsMeshStatus: Equatable, Sendable {
    enum Reachability: Equatable, Sendable {
        /// FIPS Node answered and its node runs.
        case running
        /// FIPS Node answered but its node is stopped (tunnel off).
        case stopped
        /// No answer: FIPS Node isn't installed, or its tunnel is off.
        case unreachable
    }

    var reachability: Reachability
    /// The node's own mesh key. Identifies this phone on the mesh; it is
    /// never the user's Nostr address and never signs for an account.
    var nodeNpub: String
    var meshAddress: String
    var uptime: TimeInterval
    var mtu: Int
    var peers: [FipsMeshPeer]
    /// The Nostr relays the node watches for kind 37195 adverts.
    var discoveryRelays: [String]
    /// When the snapshot was taken by the node.
    var asOf: Date

    static let unreachable = FipsMeshStatus(
        reachability: .unreachable, nodeNpub: "", meshAddress: "", uptime: 0,
        mtu: 0, peers: [], discoveryRelays: [], asOf: .now)
}

struct FipsMeshPeer: Identifiable, Equatable, Sendable {
    enum Link: String, Equatable, Sendable {
        /// Noise handshake done, traffic flowing.
        case up
        /// Dialing or handshaking.
        case connecting
        /// Was up, no traffic for a while; the node will drop it soon.
        case stale
    }

    enum Transport: String, Equatable, Sendable {
        case udp = "UDP", tcp = "TCP", ble = "Bluetooth", lan = "Local network"
    }

    /// How the node came to dial this peer.
    enum Origin: String, Equatable, Sendable {
        /// One of the recommended public nodes, chosen for this phone.
        case recommended
        /// Found through a kind 37195 advert on a discovery relay.
        case discovered
        /// Found on the local network or over Bluetooth.
        case nearby
    }

    var id: String { npub }
    var npub: String
    var displayName: String?
    var link: Link
    var transport: Transport
    var transportAddress: String
    var origin: Origin
    /// Smoothed round-trip time; nil until the first sample.
    var srttMs: Int?
    var linkedSince: Date?
    var lastSeen: Date
    var bytesIn: Int64
    var bytesOut: Int64
    /// The relays this peer's kind 37195 advert was seen on, most recent
    /// first. Empty for nearby peers (no advert involved).
    var advertRelays: [AdvertSighting]

    struct AdvertSighting: Identifiable, Equatable, Sendable {
        var id: String { relay }
        var relay: String
        var seenAt: Date
    }
}

/// Anything that can produce a status snapshot. The Settings screens only
/// talk to this, so the mock and the real tunnel read are interchangeable.
protocol FipsStatusSource: Sendable {
    func snapshot() async -> FipsMeshStatus
}

/// Holds the latest snapshot for the UI and refreshes it every few seconds
/// while a FIPS screen is on screen.
@MainActor
@Observable
final class FipsMeshStore {
    static let shared = FipsMeshStore(source: FipsMeshStore.defaultSource())

    private(set) var status: FipsMeshStatus = .unreachable
    private(set) var loaded = false
    private let source: FipsStatusSource
    private var poll: Task<Void, Never>?

    init(source: FipsStatusSource) { self.source = source }

    /// True while the screens show sample data (design phase).
    var isMock: Bool { source is MockFipsStatusSource }

    func refresh() async {
        status = await source.snapshot()
        loaded = true
    }

    func startPolling() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stopPolling() {
        poll?.cancel()
        poll = nil
    }

    /// Design phase: always the mock. `MESHIGN_MOCK_FIPS=stopped|unreachable`
    /// picks the other states for stills.
    static func defaultSource() -> FipsStatusSource {
        let mode = ProcessInfo.processInfo.environment["MESHIGN_MOCK_FIPS"] ?? "running"
        switch mode {
        case "stopped": return MockFipsStatusSource(state: .stopped)
        case "unreachable": return MockFipsStatusSource(state: .unreachable)
        default: return MockFipsStatusSource(state: .running)
        }
    }
}
