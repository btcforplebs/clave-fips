import XCTest
@testable import ClaveSignerKit

/// Tron's pre-public audit items #6 (eviction) and #7 (door side).
final class DoorRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: #6 room

    func testBelowTheCapEveryoneIsAccepted() {
        let open = [(paired: false, opened: t0)]
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0, max: 2), .accept)
    }

    func testAFreshConnectionIsNeverPushedOut() {
        // Full of connections all still in their grace: the newcomer waits,
        // the client that just connected keeps its slot to prove itself.
        let open = (0..<4).map { (paired: false, opened: t0.addingTimeInterval(Double($0))) }
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(3.5), max: 4, grace: 3), .evict(0))
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(2.9), max: 4, grace: 3), .refuse)
    }

    func testALoopOfNewcomersCannotEvictAClientInItsGrace() {
        // The real client connected at t0+9; 3 older junk connections. Each
        // new junk connection takes the oldest junk, never the client.
        var open: [(paired: Bool, opened: Date)] = [(false, t0), (false, t0.addingTimeInterval(1)), (false, t0.addingTimeInterval(2)), (false, t0.addingTimeInterval(9))]
        var now = t0.addingTimeInterval(10)
        for _ in 0..<3 {
            guard case .evict(let i) = FipsBunkerDoor.room(open, now: now, max: 4, grace: 3) else { return XCTFail("no room") }
            XCTAssertNotEqual(open[i].opened, t0.addingTimeInterval(9), "the client in its grace was evicted")
            open.remove(at: i)
            open.append((false, now))
            now = now.addingTimeInterval(0.1)
        }
        // Now all junk is fresh too: nothing to evict, the next one is refused.
        XCTAssertEqual(FipsBunkerDoor.room(open, now: now, max: 4, grace: 3), .refuse)
    }

    func testPairedConnectionsAreNeverEvicted() {
        let open = [(paired: true, opened: t0), (paired: true, opened: t0)]
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(60), max: 2), .refuse)
    }

    // MARK: #7 signature before accounts

    private var savedHosted: ((String) -> Bool)!

    override func setUp() {
        super.setUp()
        savedHosted = FipsBunkerDoor.isHosted
    }

    override func tearDown() {
        FipsBunkerDoor.isHosted = savedHosted
        FipsBunkerDoor.shared.stop()
        super.tearDown()
    }

    private func request(to account: String) throws -> [String: Any] {
        let sk = Data((0..<32).map { _ in UInt8.random(in: 1...255) })
        let ev = try LightEvent.sign(privateKey: sk, kind: 24133, content: "x", tags: [["p", account]])
        return ev.toDict()
    }

    /// Sends one EVENT to a fresh door and returns its OK line.
    private func ok(for ev: [String: Any]) async throws -> [Any] {
        let port = try await FipsBunkerDoor.shared.start()
        let ws = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        ws.resume()
        defer { ws.cancel(with: .goingAway, reason: nil) }
        let data = try JSONSerialization.data(withJSONObject: ["EVENT", ev])
        try await ws.send(.string(String(decoding: data, as: UTF8.self)))
        let reply = try await ws.receive()
        guard case .string(let s) = reply,
              let arr = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [Any] else {
            XCTFail("no OK"); return []
        }
        return arr
    }

    func testAnUnsignedProbeLearnsNothingAboutAccounts() async throws {
        // Before: a p tag for an account not here got "blocked: not
        // addressed…" without any signature, so anyone could ask cheaply.
        FipsBunkerDoor.isHosted = { _ in false }
        var ev = try request(to: String(repeating: "ab", count: 32))
        ev["sig"] = String(repeating: "00", count: 64)
        let reply = try await ok(for: ev)
        XCTAssertEqual(reply.first as? String, "OK")
        XCTAssertEqual(reply[2] as? Bool, false)
        XCTAssertEqual(reply[3] as? String, "invalid: bad signature")
    }

    func testASignedRequestGetsTheSameOKHostedOrNot() async throws {
        var asked: [String] = []
        let lock = NSLock()
        FipsBunkerDoor.isHosted = { a in lock.lock(); asked.append(a); lock.unlock(); return false }
        let account = String(repeating: "cd", count: 32)
        let reply = try await ok(for: try request(to: account))
        XCTAssertEqual(reply.first as? String, "OK")
        XCTAssertEqual(reply[2] as? Bool, true, "an account not here must look like one that is")
        XCTAssertEqual(reply[3] as? String, "")
        XCTAssertEqual(lock.withLock { asked }, [account])
    }

    func testTheAccountIsLookedUpOnlyAfterTheSignature() async throws {
        var asked = 0
        let lock = NSLock()
        FipsBunkerDoor.isHosted = { _ in lock.lock(); asked += 1; lock.unlock(); return true }
        var ev = try request(to: String(repeating: "ef", count: 32))
        ev["sig"] = String(repeating: "00", count: 64)
        _ = try await ok(for: ev)
        XCTAssertEqual(lock.withLock { asked }, 0, "a bad signature still read the Keychain")
    }
}
