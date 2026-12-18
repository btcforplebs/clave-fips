import XCTest
// One source for both builds: the app's ClaveTests and the package's
// ClaveSignerKitTests (a symlink here until the package is deleted, M4).
#if canImport(ClaveSignerKit)
@testable import ClaveSignerKit
#else
@testable import Clave
#endif

/// Tron's pre-public audit items #6 (eviction) and #7 (door side).
final class DoorRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: #6 room

    func testBelowTheCapEveryoneIsAccepted() {
        let open = [(paired: false, opened: t0, reserve: false)]
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0, max: 2), .accept)
    }

    func testAFreshConnectionIsNeverPushedOut() {
        // Full of connections all still in their grace: the newcomer waits,
        // the client that just connected keeps its slot to prove itself.
        let open = (0..<4).map { (paired: false, opened: t0.addingTimeInterval(Double($0)), reserve: false) }
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(3.5), max: 4, grace: 3), .evict(0))
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(2.9), max: 4, grace: 3, reserved: 0), .refuse)
    }

    func testALoopOfNewcomersCannotEvictAClientInItsGrace() {
        // The real client connected at t0+9; 3 older junk connections. Each
        // new junk connection takes the oldest junk, never the client.
        var open: [(paired: Bool, opened: Date, reserve: Bool)] = [(false, t0, false), (false, t0.addingTimeInterval(1), false), (false, t0.addingTimeInterval(2), false), (false, t0.addingTimeInterval(9), false)]
        var now = t0.addingTimeInterval(10)
        for _ in 0..<3 {
            guard case .evict(let i) = FipsBunkerDoor.room(open, now: now, max: 4, grace: 3) else { return XCTFail("no room") }
            XCTAssertNotEqual(open[i].opened, t0.addingTimeInterval(9), "the client in its grace was evicted")
            open.remove(at: i)
            open.append((false, now, false))
            now = now.addingTimeInterval(0.1)
        }
        // Now all junk is fresh too: nothing to evict, the next one is refused.
        XCTAssertEqual(FipsBunkerDoor.room(open, now: now, max: 4, grace: 3, reserved: 0), .refuse)
    }

    func testPairedConnectionsAreNeverEvicted() {
        let open = [(paired: true, opened: t0, reserve: false), (paired: true, opened: t0, reserve: false)]
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(60), max: 2, reserved: 0), .refuse)
    }

    // MARK: Round 2 S6: slots kept for paired clients

    func testAChurnOfFreshConnectionsStillLeavesARoomForAPairedClient() {
        // Every normal slot is a fresh junk connection in its grace: before,
        // the newcomer was refused, paired client or not.
        let fresh = (0..<4).map { (paired: false, opened: t0.addingTimeInterval(Double($0) * 0.1), reserve: false) }
        XCTAssertEqual(FipsBunkerDoor.room(fresh, now: t0.addingTimeInterval(1), max: 4, grace: 3, reserved: 2), .reserve)
        // One reserve in use, one left; both in use, refused.
        let one = fresh + [(paired: false, opened: t0, reserve: true)]
        XCTAssertEqual(FipsBunkerDoor.room(one, now: t0.addingTimeInterval(1), max: 4, grace: 3, reserved: 2), .reserve)
        let two = one + [(paired: false, opened: t0, reserve: true)]
        XCTAssertEqual(FipsBunkerDoor.room(two, now: t0.addingTimeInterval(1), max: 4, grace: 3, reserved: 2), .refuse)
    }

    func testAReserveConnectionThatProvedFreesItsReservedSlot() {
        // A paired client that came in on a reserved slot counts like any
        // paired connection, so the reserved slot is there for the next one.
        let fresh = (0..<4).map { _ in (paired: false, opened: t0, reserve: false) }
        let open = fresh + [(paired: true, opened: t0, reserve: true), (paired: false, opened: t0, reserve: true)]
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(1), max: 4, grace: 3, reserved: 2), .reserve)
    }

    func testReserveIsOnlyUsedWhenNothingCanBeEvicted() {
        let open = (0..<4).map { _ in (paired: false, opened: t0, reserve: false) }
        XCTAssertEqual(FipsBunkerDoor.room(open, now: t0.addingTimeInterval(10), max: 4, grace: 3, reserved: 2), .evict(0))
        // Unproven reserve connections are never evicted for a newcomer.
        let r = [(paired: false, opened: t0, reserve: true)] + (1..<5).map { (paired: false, opened: t0.addingTimeInterval(Double($0)), reserve: false) }
        XCTAssertEqual(FipsBunkerDoor.room(r, now: t0.addingTimeInterval(10), max: 4, grace: 3, reserved: 2), .evict(1))
    }

    // MARK: #7 signature before accounts

    private var savedHosted: ((String) -> Bool)!
    private var savedVerify: (([String: Any]) -> Bool)!
    private var savedDispatch: (@Sendable ([String: Any], String) async -> Void)!
    private var savedPaired: ((String, String) -> Bool)!

    override func setUp() {
        super.setUp()
        savedHosted = FipsBunkerDoor.isHosted
        savedVerify = FipsBunkerDoor.verify
        savedDispatch = FipsBunkerDoor.dispatch
        savedPaired = FipsBunkerDoor.isPaired
    }

    override func tearDown() {
        FipsBunkerDoor.isHosted = savedHosted
        FipsBunkerDoor.verify = savedVerify
        FipsBunkerDoor.dispatch = savedDispatch
        FipsBunkerDoor.isPaired = savedPaired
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

    // MARK: Round 1 #7 residual: the in-flight slot frees after the OK

    /// Sends `n` EVENTs on one connection; returns each OK's accepted flag.
    private func oks(_ evs: [[String: Any]]) async throws -> [Bool] {
        let port = try await FipsBunkerDoor.shared.start()
        let ws = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        ws.resume()
        defer { ws.cancel(with: .goingAway, reason: nil) }
        var out: [Bool] = []
        for ev in evs {
            let data = try JSONSerialization.data(withJSONObject: ["EVENT", ev])
            try await ws.send(.string(String(decoding: data, as: UTF8.self)))
            // One at a time: each OK comes back before the next goes.
            guard case .string(let s) = try await ws.receive(),
                  let arr = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [Any],
                  arr.first as? String == "OK" else { XCTFail("no OK"); return out }
            out.append(arr[2] as? Bool ?? false)
        }
        return out
    }

    func testHostedRequestsDoNotHoldTheirSlotPastTheOK() async throws {
        // Before: a hosted request kept its in-flight slot through the whole
        // (slow) dispatch, an unhosted one let it go at the OK, so request
        // number 9 told the two apart ("rate-limited" only when hosted).
        // Signing takes a while (here: longer than the test).
        FipsBunkerDoor.dispatch = { _, _ in try? await Task.sleep(nanoseconds: 20_000_000_000) }
        FipsBunkerDoor.isHosted = { _ in true }
        let account = String(repeating: "aa", count: 32)
        let evs = try (0..<(FipsBunkerDoor.maxInFlight + 2)).map { _ in try request(to: account) }
        let hosted = try await oks(evs)
        XCTAssertEqual(hosted, Array(repeating: true, count: evs.count))
        FipsBunkerDoor.isHosted = { _ in false }
        let evs2 = try (0..<(FipsBunkerDoor.maxInFlight + 2)).map { _ in try request(to: account) }
        let unhosted = try await oks(evs2)
        XCTAssertEqual(hosted, unhosted)
    }

    func testTheSignatureIsCheckedOffTheMainThread() async throws {
        var onMain: Bool?
        let lock = NSLock()
        let real = FipsBunkerDoor.verify
        FipsBunkerDoor.verify = { ev in lock.withLock { onMain = Thread.isMainThread }; return real(ev) }
        FipsBunkerDoor.isHosted = { _ in false }
        _ = try await ok(for: try request(to: String(repeating: "bb", count: 32)))
        XCTAssertEqual(lock.withLock { onMain }, false)
    }

    // MARK: #17 review: a door-wide cap on signer runs

    func testDispatchCapLeavesRoomForPairedClients() {
        XCTAssertTrue(FipsBunkerDoor.mayDispatch(running: 11, paired: false, max: 16, reserve: 4))
        XCTAssertFalse(FipsBunkerDoor.mayDispatch(running: 12, paired: false, max: 16, reserve: 4))
        XCTAssertTrue(FipsBunkerDoor.mayDispatch(running: 15, paired: true, max: 16, reserve: 4))
        XCTAssertFalse(FipsBunkerDoor.mayDispatch(running: 16, paired: true, max: 16, reserve: 4))
    }

    func testAFloodFromAStrangerCannotPileUpSignerRuns() async throws {
        // Tron's repro: one connection, one unpaired key, a hosted account,
        // a slow signer, 200 requests each sent after the last OK.
        let lock = NSLock()
        var running = 0, peak = 0
        FipsBunkerDoor.dispatch = { _, _ in
            lock.withLock { running += 1; peak = max(peak, running) }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            lock.withLock { running -= 1 }
        }
        FipsBunkerDoor.isHosted = { _ in true }
        FipsBunkerDoor.isPaired = { _, _ in false }
        let account = String(repeating: "dd", count: 32)
        let sk = Data((0..<32).map { _ in UInt8.random(in: 1...255) })
        let evs = try (0..<200).map { i in
            try LightEvent.sign(privateKey: sk, kind: 24133, content: "x\(i)", tags: [["p", account]]).toDict()
        }
        let got = try await oks(evs)
        XCTAssertEqual(got, Array(repeating: true, count: 200), "dropped requests must get the same OK")
        let cap = FipsBunkerDoor.maxDispatching - FipsBunkerDoor.pairedDispatchReserve
        XCTAssertLessThanOrEqual(lock.withLock { peak }, cap)
        XCTAssertLessThanOrEqual(FipsBunkerDoor.shared.peakDispatchingNow, cap)
    }

    // MARK: #17 follow-up: a reserve slot runs nothing before the decision

    /// Fills every normal slot with fresh connections, then sends 3 EVENTs
    /// back to back on a reserve connection while its first is checked.
    /// Returns how many reached the signer.
    private func reserveRun(paired: Bool) async throws -> Int {
        let lock = NSLock()
        var ran = 0
        FipsBunkerDoor.dispatch = { _, _ in lock.withLock { ran += 1 } }
        FipsBunkerDoor.isHosted = { _ in true }
        FipsBunkerDoor.isPaired = { _, _ in paired }
        let real = FipsBunkerDoor.verify
        // Slow check, so EVENTs 2 and 3 land while the first is decided.
        FipsBunkerDoor.verify = { ev in Thread.sleep(forTimeInterval: 0.3); return real(ev) }
        let port = try await FipsBunkerDoor.shared.start()
        let url = URL(string: "ws://127.0.0.1:\(port)")!
        var fillers: [URLSessionWebSocketTask] = []
        defer { fillers.forEach { $0.cancel(with: .goingAway, reason: nil) } }
        for i in 0..<FipsBunkerDoor.maxConnections {
            let ws = URLSession.shared.webSocketTask(with: url)
            ws.resume()
            try await ws.send(.string(#"["REQ","f\#(i)"]"#))
            _ = try await ws.receive()  // EOSE: the door holds it
            fillers.append(ws)
        }
        let ws = URLSession.shared.webSocketTask(with: url)
        ws.resume()
        defer { ws.cancel(with: .goingAway, reason: nil) }
        let account = String(repeating: "ee", count: 32)
        let sk = Data((0..<32).map { _ in UInt8.random(in: 1...255) })
        for i in 0..<3 {
            let ev = try LightEvent.sign(privateKey: sk, kind: 24133, content: "r\(i)", tags: [["p", account]]).toDict()
            let data = try JSONSerialization.data(withJSONObject: ["EVENT", ev])
            try await ws.send(.string(String(decoding: data, as: UTF8.self)))
        }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        return lock.withLock { ran }
    }

    func testAStrangerOnAReserveSlotReachesTheSignerWithNothing() async throws {
        let ran = try await reserveRun(paired: false)
        XCTAssertEqual(ran, 0, "EVENTs that waited for the decision still ran")
    }

    func testAPairedClientOnAReserveSlotGetsAllItsRequests() async throws {
        let ran = try await reserveRun(paired: true)
        XCTAssertEqual(ran, 3, "EVENTs sent while the first was decided were lost")
    }
}
