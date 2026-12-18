import XCTest
@testable import Clave

/// Tron audit #9: the node npub comes only from a signed v2 `hello`, pinned
/// on first sight. Vectors from fips-apple
/// app/Nearby/Tests/FipsNodeNearbyTests/BridgeV2Vectors.json (`hello`,
/// `hello_reject`).
final class FipsNodeHelloTests: XCTestCase {
    let node = "npub1rv00xuwn8fh4z6gls54aaksjfwfupftajfwckaevwfz5cn59jl9s2a0w9t"
    let copycat = "npub18deueyq8z9g7gmfktceftfg60ykdfp432rqqappzunhh40xylxsq59tccj"
    let nc = FipsNodeBridge.unhex("000102030405060708090a0b0c0d0e0f", bytes: 16)!
    let app = FipsNodeBridge.unhex("6f49de2607323a327d70a5abd966f67c6471e8d91b0a1febf7b84ee213935e71", bytes: 32)!
    let goodSig = "37938547e2292e6c325ba506e7ce19c5e1557a428b364871610cdf8f118f0e00332dbb275a4cfbd09e9413c6704c396f69e070243a1200f0151204e327e3f2c2"
    let copycatSig = "138201980e7eb31a6ffd0643b9c6dc3ab12053b7b63ea17b4e4b6cc8bd681261c53adb1b0d5a15d6dd127bc9f48ae6b03d657a06a66370d6161ed236920bd7b3"

    func reply(node: String, sig: String) -> Data {
        Data(#"{"v":2,"op":"hello","ok":"hello","api":1,"node":"\#(node)","run":"5e1d0c0b0a090807","ns":"f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff","sig":"\#(sig)"}"#.utf8)
    }

    func testASignedHelloGivesTheNode() {
        XCTAssertEqual(FipsNodeBridge.check(reply(node: node, sig: goodSig), nc: nc, app: app, pinned: nil), .node(node))
        XCTAssertEqual(FipsNodeBridge.check(reply(node: node, sig: goodSig), nc: nc, app: app, pinned: node), .node(node))
    }

    func testASquatterWithItsOwnGoodSignatureIsNotYourNode() {
        XCTAssertEqual(FipsNodeBridge.check(reply(node: copycat, sig: copycatSig), nc: nc, app: app, pinned: node), .notYours)
    }

    func testAnUnsignedOrForgedNpubProvesNothing() {
        // The node npub with someone else's signature, or a flipped bit.
        XCTAssertNil(FipsNodeBridge.check(reply(node: node, sig: copycatSig), nc: nc, app: app, pinned: nil))
        var bad = Array(goodSig); bad[0] = bad[0] == "3" ? "4" : "3"
        XCTAssertNil(FipsNodeBridge.check(reply(node: node, sig: String(bad)), nc: nc, app: app, pinned: nil))
        // A reply to another challenge (replayed) doesn't verify.
        var nc2 = nc; nc2[0] ^= 1
        XCTAssertNil(FipsNodeBridge.check(reply(node: node, sig: goodSig), nc: nc2, app: app, pinned: nil))
        // The old unsigned v1 status shape is no longer believed.
        let v1 = Data(#"{"v":1,"ok":"status","running":true,"npub":"\#(copycat)"}"#.utf8)
        XCTAssertNil(FipsNodeBridge.check(v1, nc: nc, app: app, pinned: nil))
    }

    func testNodeStoppedAndApiLevel() {
        XCTAssertEqual(FipsNodeBridge.check(Data(#"{"v":2,"op":"hello","error":"node_stopped"}"#.utf8), nc: nc, app: app, pinned: nil), .stopped)
        XCTAssertEqual(FipsNodeBridge.check(Data(#"{"v":2,"op":"hello","error":"api_level","min":1,"max":1}"#.utf8), nc: nc, app: app, pinned: nil), .tooOld)
    }

    func testHexIsStrict() {
        XCTAssertNil(FipsNodeBridge.unhex("0G", bytes: 1))
        XCTAssertNil(FipsNodeBridge.unhex("AB", bytes: 1), "uppercase is not the wire's hex")
        XCTAssertNil(FipsNodeBridge.unhex("00", bytes: 2))
        XCTAssertEqual(FipsNodeBridge.unhex("0a", bytes: 1), Data([10]))
    }

    /// Audit round 2, S7: Settings can forget the pin, and the next signed
    /// hello (a reset FIPS Node's new key) is then trusted.
    func testForgettingThePinTrustsTheNextNode() {
        let saved = FipsNodePin.pinned
        defer { FipsNodePin.pinned = saved }
        FipsNodePin.pinned = node
        XCTAssertEqual(FipsNodeBridge.check(reply(node: copycat, sig: copycatSig), nc: nc, app: app, pinned: FipsNodePin.pinned), .notYours)
        FipsNodePin.forget()
        XCTAssertNil(FipsNodePin.pinned)
        XCTAssertEqual(FipsNodeBridge.check(reply(node: copycat, sig: copycatSig), nc: nc, app: app, pinned: FipsNodePin.pinned), .node(copycat))
    }
}
