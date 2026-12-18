import XCTest
import Network
@testable import Clave

/// Tron's must-fixes 1 and 2 on locked signing: door ids are never reused,
/// a link the door closed is forgotten, and the live line has a size cap.
@MainActor
final class ParkedCapsTests: XCTestCase {
    final class Link: DoorLink, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [Data] = []
        func send(_ text: Data) { lock.withLock { sent.append(text) } }
        func close() {}
        var count: Int { lock.withLock { sent.count } }
    }

    override func tearDown() {
        FipsBunkerDoor.shared.stop()
        super.tearDown()
    }

    func testDoorIdsAreNeverReused() {
        var ids = Set<UInt64>()
        for _ in 0..<1000 {
            // A fresh Conn each time, at an address the last one freed.
            guard let id = FipsBunkerDoor.shared.attachParked(Link()) else { return XCTFail("no room") }
            XCTAssertTrue(ids.insert(id).inserted, "id \(id) came back")
            FipsBunkerDoor.shared.detachParked(id)
        }
    }

    func testAFrameOnAClosedIdReachesNoOtherConnection() async throws {
        guard let a = FipsBunkerDoor.shared.attachParked(Link()) else { return XCTFail("no room") }
        FipsBunkerDoor.shared.stop() // the door closes A (as by deadline or evict)
        let b = Link()
        guard FipsBunkerDoor.shared.attachParked(b) != nil else { return XCTFail("no room") }
        FipsBunkerDoor.shared.receiveParked(Data(#"["REQ","s",{}]"#.utf8), on: a)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(b.count, 0, "stream A's frame ran as stream B")
    }

    func testAParkedLinkTheDoorClosesIsForgotten() async {
        let line = LiveLine()
        let closed = expectation(description: "onClose")
        var got: ParkedLink?
        let l = ParkedLink(conn: "c1", line: line) { got = $0; closed.fulfill() }
        l.close()
        await fulfillment(of: [closed], timeout: 2)
        XCTAssertTrue(got === l)
    }

    // MARK: live line cap

    /// A loopback server that sends `payload` to whoever connects.
    private func serve(_ payload: Data) throws -> (NWListener, UInt16) {
        let l = try NWListener(using: .tcp, on: .any)
        l.newConnectionHandler = { c in
            c.start(queue: .global())
            c.send(content: payload, completion: .contentProcessed { _ in })
        }
        let up = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { if case .ready = $0 { up.signal() } }
        l.start(queue: .global())
        _ = up.wait(timeout: .now() + 5)
        return (l, l.port?.rawValue ?? 0)
    }

    func testALineWithNoEndClosesTheLiveLine() async throws {
        let (srv, port) = try serve(Data(repeating: 0x41, count: LockedSign.maxBodyBytes + 100_000))
        defer { srv.cancel() }
        let line = LiveLine()
        let closed = expectation(description: "closed")
        line.onClosed = { closed.fulfill() }
        line.onLines = { _ in XCTFail("no line was finished") }
        line.open(.init(port: port, token: "t"))
        await fulfillment(of: [closed], timeout: 10)
        XCTAssertFalse(line.isOpen)
    }

    func testAShortLineStillArrives() async throws {
        let (srv, port) = try serve(Data(#"{"op":"closed","conn":"c"}"#.utf8 + [0x0A]))
        defer { srv.cancel() }
        let line = LiveLine()
        let got = expectation(description: "line")
        line.onLines = { d in XCTAssertEqual(ParkWire.parse(d), [.closed(conn: "c")]); got.fulfill() }
        line.open(.init(port: port, token: "t"))
        await fulfillment(of: [got], timeout: 5)
        XCTAssertTrue(line.isOpen)
        line.close("test done")
    }
}
