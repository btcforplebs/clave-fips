import Network
import UIKit
import XCTest
@testable import Clave

/// G3 (12 mini, 12-18): after Meshign was suspended, a wake reused the old
/// live line, which the node had already dropped, so the sign reply was lost
/// and no background time was taken. A wake must open a fresh line, write
/// nothing more to the old one, and hold background time.
@MainActor
final class LiveLineTests: XCTestCase {
    /// A loopback node stand-in: counts connections and what each one got.
    final class FakeNode: @unchecked Sendable {
        let listener: NWListener
        private let lock = NSLock()
        private var got: [Int: Data] = [:]
        private var conns: [NWConnection] = []
        private(set) var port: UInt16 = 0

        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
        }

        func start() async throws {
            let ready = XCTestExpectation(description: "listening")
            listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
            listener.start(queue: .global())
            await XCTWaiter().fulfillment(of: [ready], timeout: 3)
            port = listener.port?.rawValue ?? 0
        }

        private func accept(_ c: NWConnection) {
            let i: Int = lock.withLock { conns.append(c); return conns.count - 1 }
            c.start(queue: .global())
            read(c, i)
        }

        private func read(_ c: NWConnection, _ i: Int) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, fin, err in
                guard let self else { return }
                if let d { self.lock.withLock { self.got[i, default: Data()].append(d) } }
                if !fin && err == nil { self.read(c, i) }
            }
        }

        var connections: Int { lock.withLock { conns.count } }
        func text(_ i: Int) -> String { lock.withLock { String(decoding: got[i] ?? Data(), as: UTF8.self) } }
    }

    private func wait(_ what: String, _ cond: @escaping () -> Bool) async {
        for _ in 0..<60 where !cond() { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(cond(), what)
    }

    func testAWakeOpensAFreshLineAndNeverWritesToTheOldOne() async throws {
        let node = try FakeNode()
        try await node.start()
        let reg = ParkWire.Registration(port: node.port, token: "t0k")
        let line = LiveLine()
        var begun = 0
        line.background = { true }
        line.beginTask = { _ in begun += 1; return UIBackgroundTaskIdentifier(rawValue: 4242) }
        line.endTask = { _ in }
        line.freshFor = 0  // the old line is stale (Meshign slept for minutes)

        line.open(reg)
        await wait("first line connects") { node.connections == 1 }
        await wait("first line says hello") { node.text(0).contains("\"live\"") }

        // Meshign was suspended; iOS wakes it for a parked download.
        line.reopen(reg)
        await wait("a wake makes a NEW connection, it does not reuse the old line") { node.connections == 2 }
        await wait("the new line says hello") { node.text(1).contains("\"live\"") }
        line.send(ParkWire.done("f1"))
        await wait("the reply goes out on the new line") { node.text(1).contains("\"f1\"") }
        XCTAssertFalse(node.text(0).contains("\"f1\""), "nothing is written to the old line")
        XCTAssertEqual(line.connects, 2)
        XCTAssertTrue(line.holdsBackgroundTime, "the sign and its reply run under background time")
        XCTAssertEqual(begun, 1, "one background task, not one per reopen")
        line.close("test end")
        node.listener.cancel()
    }

    /// Tron #27: two wakes close together. A reply queued before the new line
    /// is ready survives a second reopen and goes out on the final line.
    func testAReplyQueuedBeforeReadySurvivesASecondReopen() async throws {
        for fresh: TimeInterval in [0, 5] {
            let node = try FakeNode()
            try await node.start()
            let reg = ParkWire.Registration(port: node.port, token: "t0k")
            let line = LiveLine()
            line.background = { false }
            line.freshFor = fresh
            line.reopen(reg)                  // wake 1
            line.send(ParkWire.done("w1"))    // before .ready: queued
            line.reopen(reg)                  // wake 2, right after
            let final = fresh == 0 ? 2 : 1
            await wait("connections (fresh \(fresh))") { node.connections == final }
            await wait("wake 1's reply arrives on the final line (fresh \(fresh))") { node.text(final - 1).contains("\"w1\"") }
            XCTAssertEqual(node.connections, final, fresh == 0 ? "a stale line is replaced" : "a line just made by a wake is kept")
            line.close("test end")
            node.listener.cancel()
        }
    }

    /// Spike T9: background time ends once nothing happens for `idleSeconds`,
    /// not when iOS takes it back.
    func testBackgroundTimeEndsWhenIdle() async throws {
        let node = try FakeNode()
        try await node.start()
        let line = LiveLine()
        var ended = 0
        line.background = { true }
        line.beginTask = { _ in UIBackgroundTaskIdentifier(rawValue: 7) }
        line.endTask = { _ in ended += 1 }
        line.idleSeconds = 0.3
        line.reopen(ParkWire.Registration(port: node.port, token: "t0k"))
        XCTAssertTrue(line.holdsBackgroundTime)
        await wait("ended after idle") { ended == 1 && !line.holdsBackgroundTime }
        await wait("the line itself stays open") { line.isOpen && node.connections == 1 }
        line.close("test end")
        node.listener.cancel()
    }

    /// Foreground keeps a working line: `open` doesn't churn it.
    func testOpenKeepsALiveLine() async throws {
        let node = try FakeNode()
        try await node.start()
        let reg = ParkWire.Registration(port: node.port, token: "t0k")
        let line = LiveLine()
        line.background = { false }
        line.open(reg)
        line.open(reg)
        await wait("one connection") { node.connections == 1 }
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(node.connections, 1)
        XCTAssertFalse(line.holdsBackgroundTime)
        line.close("test end")
        node.listener.cancel()
    }

    /// After a node restart the registration is new: a reopen goes to the
    /// new port at once, even while the old line is "fresh".
    func testAReopenOnANewRegistrationLeavesTheFreshOldLine() async throws {
        let old = try FakeNode(), new = try FakeNode()
        try await old.start(); try await new.start()
        let line = LiveLine()
        line.background = { false }
        line.freshFor = 60
        line.reopen(ParkWire.Registration(port: old.port, token: "a"))
        await wait("old line up") { old.connections == 1 }
        line.reopen(ParkWire.Registration(port: new.port, token: "b"))
        await wait("new line up") { new.connections == 1 }
        await wait("hello with the new token") { new.text(0).contains("\"token\":\"b\"") }
        line.close("test end")
        old.listener.cancel(); new.listener.cancel()
    }
}
