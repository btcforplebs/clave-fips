import XCTest
@testable import Clave

final class ParkWireTests: XCTestCase {
    private func json(_ d: Data) -> [String: Any] {
        XCTAssertEqual(d.last, UInt8(ascii: "\n"))
        return (try? JSONSerialization.jsonObject(with: d.dropLast())) as? [String: Any] ?? [:]
    }

    func testRegisterAsksForTheSignerPort() {
        let o = json(ParkWire.registerRequest(app: "meshign"))
        XCTAssertEqual(o["op"] as? String, "park.register")
        XCTAssertEqual(o["v"] as? Int, 2)
        XCTAssertEqual(o["port"] as? Int, 4846)
        XCTAssertEqual(o["app"] as? String, "meshign")
        XCTAssertNil(o["token"], "the first register has no token")
        let renew = json(ParkWire.registerRequest(app: "meshign", token: "t1"))
        XCTAssertEqual(renew["token"] as? String, "t1", "a later register renews with the token")
        XCTAssertNil(json(ParkWire.registerRequest(app: "meshign", token: ""))["token"])
        let both = json(ParkWire.registerRequest(app: "meshign", token: "t1", waitKey: "w1"))
        XCTAssertEqual(both["wait_key"] as? String, "w1", "kept by a restarted node if its hash matches")
        XCTAssertNil(json(ParkWire.registerRequest(app: "meshign", token: "t1", waitKey: ""))["wait_key"])
    }

    func testRegisterReplies() {
        XCTAssertEqual(ParkWire.parseRegister(Data(#"{"op":"park.register","port":4910,"token":"t1","wait_key":"w1"}"#.utf8)),
                       .ok(.init(port: 4910, token: "t1", waitKey: "w1")))
        XCTAssertEqual(ParkWire.parseRegister(Data(#"{"op":"park.register","port":4910,"token":"t1"}"#.utf8)), .unsupported,
                       "a node from before the split would want the control token in every wait URL")
        XCTAssertEqual(ParkWire.parseRegister(Data(#"{"error":"unknown_op"}"#.utf8)), .unsupported)
        XCTAssertEqual(ParkWire.parseRegister(Data(#"{"op":"park.register","error":"api_level"}"#.utf8)), .unsupported)
        XCTAssertEqual(ParkWire.parseRegister(Data(#"{"op":"park.register","error":"busy"}"#.utf8)), .refused("busy"))
        XCTAssertNil(ParkWire.parseRegister(Data(#"{"op":"park.register","port":0,"token":"t"}"#.utf8)))
        XCTAssertNil(ParkWire.parseRegister(Data(#"{"op":"park.register","port":4910,"token":""}"#.utf8)))
        XCTAssertNil(ParkWire.parseRegister(Data(#"{"op":"status"}"#.utf8)))
    }

    func testAWaitBodyWithTrickleAndSeveralFrames() {
        let body = Data("""
          \("   ")
        {"op":"in","id":"f1","conn":"c1","peer":"npub1x","msg":"[\\"EVENT\\",{}]"}

        {"op":"closed","conn":"c0"}
        {"op":"in","id":"f2","conn":"c1","msg":"[\\"REQ\\",\\"s\\"]"}
        {"op":"mystery"}
        not json
        """.utf8)
        XCTAssertEqual(ParkWire.parse(body), [
            .frame(id: "f1", conn: "c1", peer: "npub1x", msg: #"["EVENT",{}]"#),
            .closed(conn: "c0"),
            .frame(id: "f2", conn: "c1", peer: "", msg: #"["REQ","s"]"#),
        ])
    }

    func testAFrameWithoutAnIdIsDropped() {
        // No id, no `done`: the node would re-send it forever.
        XCTAssertEqual(ParkWire.parse(Data(#"{"op":"in","id":"","conn":"c","msg":"x"}"#.utf8)), [])
    }

    func testLines() {
        XCTAssertEqual(json(ParkWire.hello(token: "t")) as NSDictionary, ["op": "live", "token": "t"])
        XCTAssertEqual(json(ParkWire.heartbeat()) as NSDictionary, ["op": "hb"])
        XCTAssertEqual(json(ParkWire.done("f1")) as NSDictionary, ["op": "done", "id": "f1"])
        XCTAssertEqual(json(ParkWire.out(conn: "c1", msg: Data(#"["OK","a",true,""]"#.utf8))) as NSDictionary,
                       ["op": "out", "conn": "c1", "msg": #"["OK","a",true,""]"#])
        XCTAssertEqual(json(ParkWire.close(conn: "c1")) as NSDictionary, ["op": "close", "conn": "c1"])
        XCTAssertEqual(ParkWire.waitURL(.init(port: 4910, token: "t", waitKey: "w"), slot: 3).absoluteString,
                       "http://127.0.0.1:4910/park/wait?slot=3&key=w")
        XCTAssertFalse(ParkWire.waitURL(.init(port: 4910, token: "secret", waitKey: "w"), slot: 3).absoluteString.contains("secret"),
                       "the control token never rides in a URL")
    }

    // A frame the node re-sends (no `done` within 5 s) reaches the door once.
    func testAResentFrameIsHandledOnce() {
        var l = FrameLedger()
        XCTAssertTrue(l.firstTime("f1"))
        XCTAssertFalse(l.firstTime("f1"))
        XCTAssertTrue(l.firstTime("f2"))
    }

    // 12 mini, 12-18: after a node restart the node numbers frames from f1
    // again; a new request's frames must not be taken for resends.
    func testAfterANodeRestartTheSameIdsAreNewFrames() {
        var l = FrameLedger()
        XCTAssertTrue(l.firstTime("f1"))
        XCTAssertTrue(l.firstTime("f2"))
        l.newRun()
        XCTAssertTrue(l.firstTime("f1"))
        XCTAssertTrue(l.firstTime("f2"))
        XCTAssertFalse(l.firstTime("f2"), "a resend in the new run is still caught")
    }

    func testTheLedgerForgetsOnlyTheOldest() {
        var l = FrameLedger()
        for i in 0..<(FrameLedger.keep + 1) { XCTAssertTrue(l.firstTime("f\(i)")) }
        XCTAssertTrue(l.firstTime("f0"), "the oldest id should have been let go")
        XCTAssertFalse(l.firstTime("f\(FrameLedger.keep)"))
    }
}
