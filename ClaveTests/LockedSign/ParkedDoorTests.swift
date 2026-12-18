import XCTest
@testable import Clave

/// A parked connection gets exactly the door's websocket rules.
final class ParkedDoorTests: XCTestCase {
    final class Link: DoorLink, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [[Any]] = []
        private(set) var closed = false
        var onSend: (() -> Void)?
        func send(_ text: Data) {
            let a = (try? JSONSerialization.jsonObject(with: text)) as? [Any] ?? []
            lock.withLock { sent.append(a) }
            onSend?()
        }
        func close() { lock.withLock { closed = true } }
        var messages: [[Any]] { lock.withLock { sent } }
    }

    private var savedHosted: ((String) -> Bool)!
    private var savedDispatch: (@Sendable ([String: Any], String) async -> Void)!

    override func setUp() {
        super.setUp()
        savedHosted = FipsBunkerDoor.isHosted
        savedDispatch = FipsBunkerDoor.dispatch
    }

    override func tearDown() {
        FipsBunkerDoor.isHosted = savedHosted
        FipsBunkerDoor.dispatch = savedDispatch
        FipsBunkerDoor.shared.stop()
        super.tearDown()
    }

    private func request(to account: String) throws -> [String: Any] {
        let sk = Data((0..<32).map { _ in UInt8.random(in: 1...255) })
        return try LightEvent.sign(privateKey: sk, kind: 24133, content: "x", tags: [["p", account]]).toDict()
    }

    private func send(_ ev: [String: Any], on link: Link) async throws -> [Any] {
        guard let id = FipsBunkerDoor.shared.attachParked(link) else { XCTFail("no room"); return [] }
        let got = expectation(description: "OK")
        link.onSend = { got.fulfill() }
        FipsBunkerDoor.shared.receiveParked(try JSONSerialization.data(withJSONObject: ["EVENT", ev]), on: id)
        await fulfillment(of: [got], timeout: 5)
        return link.messages.first ?? []
    }

    func testABadSignatureIsRefusedOnAParkedConnection() async throws {
        FipsBunkerDoor.isHosted = { _ in true }
        var ev = try request(to: String(repeating: "ab", count: 32))
        ev["sig"] = String(repeating: "00", count: 64)
        let ok = try await send(ev, on: Link())
        XCTAssertEqual(ok.first as? String, "OK")
        XCTAssertEqual(ok[2] as? Bool, false)
        XCTAssertEqual(ok[3] as? String, "invalid: bad signature")
    }

    func testAParkedRequestReachesTheSigner() async throws {
        let account = String(repeating: "cd", count: 32)
        FipsBunkerDoor.isHosted = { _ in true }
        let reached = expectation(description: "dispatch")
        FipsBunkerDoor.dispatch = { _, a in if a == account { reached.fulfill() } }
        let ok = try await send(try request(to: account), on: Link())
        XCTAssertEqual(ok[2] as? Bool, true)
        await fulfillment(of: [reached], timeout: 5)
    }

    func testAnOversizedFrameIsRefused() async throws {
        let link = Link()
        guard let id = FipsBunkerDoor.shared.attachParked(link) else { return XCTFail("no room") }
        let got = expectation(description: "NOTICE")
        link.onSend = { got.fulfill() }
        FipsBunkerDoor.shared.receiveParked(Data(repeating: 0x20, count: FipsBunkerDoor.maxMessageBytes + 1), on: id)
        await fulfillment(of: [got], timeout: 5)
        XCTAssertEqual(link.messages.first?.first as? String, "NOTICE")
    }
}
