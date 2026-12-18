import XCTest
@testable import Clave

/// The mesh screens read the live bridge in Release and never fall back to
/// sample data: whatever the node didn't report stays empty.
final class BridgeFipsStatusSourceTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let node = "npub1jtxgl02s405vcgrh2f7nhnc4glsnx2ju7afwhmq43uaxpgc8n4hqp7mfsu"
    private let peer = "npub1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqsfhr0g"

    func testNoAnswerIsUnreachable() {
        let s = BridgeFipsStatusSource.parse(nil, now: now)
        XCTAssertEqual(s.reachability, .unreachable)
        XCTAssertTrue(s.peers.isEmpty)
        XCTAssertEqual(s.nodeNpub, "")
    }

    func testStoppedComesAlone() {
        let s = BridgeFipsStatusSource.parse(["v": 1, "op": "status", "ok": "status", "running": false], now: now)
        XCTAssertEqual(s.reachability, .stopped)
        XCTAssertTrue(s.peers.isEmpty)
        XCTAssertEqual(s.nodeNpub, "")
    }

    func testRunningMapsOnlyWhatTheNodeSent() {
        let reply: [String: Any] = [
            "v": 1, "op": "status", "ok": "status", "running": true,
            "npub": node, "address": "fd62::1", "mtu": 1280, "uptime_s": 93,
            "peers_total": 1,
            "peers": [["npub": peer, "display_name": "pad", "connectivity": "direct",
                       "last_seen_ms": 2_000, "authenticated_at_ms": 1_799_999_000_000,
                       "srtt_ms": 42, "transport": "udp", "transport_addr": "203.0.113.5:2121"]],
        ]
        let s = BridgeFipsStatusSource.parse(reply, now: now)
        XCTAssertEqual(s.reachability, .running)
        XCTAssertEqual(s.nodeNpub, node)
        XCTAssertEqual(s.meshAddress, "fd62::1")
        XCTAssertEqual(s.mtu, 1280)
        XCTAssertEqual(s.uptime, 93)
        XCTAssertTrue(s.peerFeed)
        XCTAssertTrue(s.discoveryRelays.isEmpty, "the bridge has no discovery relays: none are invented")
        XCTAssertEqual(s.peers.count, 1)
        let p = s.peers[0]
        XCTAssertEqual(p.npub, peer)
        XCTAssertEqual(p.displayName, "pad")
        XCTAssertEqual(p.link, .up)
        XCTAssertEqual(p.srttMs, 42)
        XCTAssertEqual(p.transport, .udp)
        XCTAssertEqual(p.transportAddress, "203.0.113.5:2121")
        XCTAssertNil(p.origin)
        XCTAssertNil(p.bytesIn)
        XCTAssertNil(p.bytesOut)
        XCTAssertTrue(p.advertRelays.isEmpty)
        XCTAssertEqual(p.lastSeen, now.addingTimeInterval(-2))
        XCTAssertEqual(p.linkedSince, Date(timeIntervalSince1970: 1_799_999_000))
    }

    func testMinimalPeerHidesUnknownFields() {
        let reply: [String: Any] = ["ok": "status", "running": true, "npub": node,
                                    "peers": [["npub": peer, "connectivity": "direct"], ["npub": "junk"]]]
        let s = BridgeFipsStatusSource.parse(reply, now: now)
        XCTAssertEqual(s.meshAddress, "")
        XCTAssertEqual(s.mtu, 0)
        XCTAssertEqual(s.peers.count, 1, "rows without a valid npub are dropped")
        XCTAssertNil(s.peers[0].transport)
        XCTAssertNil(s.peers[0].transportAddress)
        XCTAssertNil(s.peers[0].srttMs)
        XCTAssertNil(s.peers[0].displayName)
    }

    func testReadErrorMeansNoPeerFeed() {
        let s = BridgeFipsStatusSource.parse(["ok": "status", "running": true, "npub": node,
                                             "peers": [], "read_error": "timeout"], now: now)
        XCTAssertEqual(s.reachability, .running)
        XCTAssertFalse(s.peerFeed)
    }

    @MainActor
    func testDefaultSourceIsTheBridgeWithoutTheMockSwitch() throws {
        // The test host runs without MESHIGN_MOCK_FIPS / MESHIGN_STILL.
        let env = ProcessInfo.processInfo.environment
        guard env["MESHIGN_MOCK_FIPS"] == nil, env["MESHIGN_STILL"] == nil else {
            throw XCTSkip("mock switch set in this environment")
        }
        XCTAssertTrue(FipsMeshStore.defaultSource() is BridgeFipsStatusSource)
        XCTAssertFalse(FipsMeshStore(source: FipsMeshStore.defaultSource()).isMock)
    }
}
