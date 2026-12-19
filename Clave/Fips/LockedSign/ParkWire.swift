import Foundation

/// The wire between Meshign and FIPS Node's parked service (locked signing).
///
/// PROPOSED: FIPS Node does not speak this yet. It is the client half of the
/// `park` op that fips-apple adds in step F1 (PLANS/MESHIGN_LOCKED_SIGN_BUILD_PLAN
/// _2026_12_18.md §2.1); `docs/LOCKED_SIGN_PARK_WIRE.md` here is the draft
/// contract. Until then `park.register` gets no answer or `unknown_op`, and
/// locked signing stays off (`LockedSign.State.unsupported`).
///
/// Everything is JSON lines. The node never sees a key: frames carry a
/// client's NIP-01 text (its NIP-46 requests are NIP-44 ciphertext inside).
nonisolated enum ParkWire {
    /// The node's answer to `park.register`.
    struct Registration: Equatable {
        /// Loopback TCP port for the live line and the parked HTTP waits.
        let port: UInt16
        /// The control token: proves the live line, a renew and an
        /// unregister are Meshign's. Never in a URL (Tron, credential split).
        let token: String
        /// Goes in the parked waits' URL and only receives wait answers: an
        /// app squatting the port while the node is down could catch it, and
        /// with it pull frames but never mark one done.
        let waitKey: String

        init(port: UInt16, token: String, waitKey: String = "") {
            self.port = port; self.token = token; self.waitKey = waitKey
        }
    }

    enum RegisterReply: Equatable {
        case ok(Registration)
        /// The node is older than the parked service.
        case unsupported
        case refused(String)
    }

    /// One thing the node hands Meshign.
    enum In: Equatable {
        /// A client's NIP-01 message on mesh stream `conn` from `peer`.
        case frame(id: String, conn: String, peer: String, msg: String)
        /// The node closed mesh stream `conn`.
        case closed(conn: String)
    }

    static let signerPort: UInt16 = 4846

    /// `token`: the one this node gave Meshign before. The node hands its
    /// token out only to the first register of a run; a later one must
    /// carry it (a renew) or is refused, so no other app can ask for it.
    /// `waitKey`: the one held, so after a node restart the node keeps it and
    /// the waits already parked with it go on working.
    static func registerRequest(app: String, port: UInt16 = signerPort, token: String? = nil, waitKey: String? = nil) -> Data {
        var o: [String: Any] = ["v": 2, "op": "park.register", "api": 1, "app": app, "port": Int(port)]
        if let token, !token.isEmpty { o["token"] = token }
        if let waitKey, !waitKey.isEmpty { o["wait_key"] = waitKey }
        return line(o)
    }

    static func parseRegister(_ d: Data) -> RegisterReply? {
        guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              o["op"] as? String == "park.register" || o["error"] as? String == "unknown_op" else { return nil }
        if let e = o["error"] as? String {
            return e == "unknown_op" || e == "api_level" ? .unsupported : .refused(e)
        }
        guard let p = o["port"] as? Int, (1...65535).contains(p),
              let t = o["token"] as? String, !t.isEmpty else { return nil }
        // A node from before the credential split would have the control
        // token ride in every wait URL: not used.
        guard let w = o["wait_key"] as? String, !w.isEmpty else { return .unsupported }
        return .ok(Registration(port: UInt16(p), token: t, waitKey: w))
    }

    /// Frames in a parked wait's body or on the live line. Blank lines and the
    /// node's trickle bytes (spaces) are skipped, and so is anything unknown.
    static func parse(_ body: Data) -> [In] {
        body.split(separator: UInt8(ascii: "\n")).compactMap { raw -> In? in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any],
                  let op = o["op"] as? String else { return nil }
            switch op {
            case "in":
                guard let id = o["id"] as? String, !id.isEmpty, let conn = o["conn"] as? String,
                      let msg = o["msg"] as? String else { return nil }
                return .frame(id: id, conn: conn, peer: o["peer"] as? String ?? "", msg: msg)
            case "closed":
                guard let conn = o["conn"] as? String else { return nil }
                return .closed(conn: conn)
            default:
                return nil
            }
        }
    }

    static func hello(token: String) -> Data { line(["op": "live", "token": token]) }
    static func heartbeat() -> Data { line(["op": "hb"]) }
    static func done(_ id: String) -> Data { line(["op": "done", "id": id]) }
    static func out(conn: String, msg: Data) -> Data {
        line(["op": "out", "conn": conn, "msg": String(decoding: msg, as: UTF8.self)])
    }
    static func close(conn: String) -> Data { line(["op": "close", "conn": conn]) }

    static func waitURL(_ r: Registration, slot: Int) -> URL {
        URL(string: "http://127.0.0.1:\(r.port)/park/wait?slot=\(slot)&key=\(r.waitKey)")!
    }

    private static func line(_ o: [String: Any]) -> Data {
        var d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        d.append(UInt8(ascii: "\n"))
        return d
    }
}
