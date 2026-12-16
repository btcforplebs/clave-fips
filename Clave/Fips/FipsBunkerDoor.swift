import Foundation
import Network
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "fips-door")

/// Clave's NIP-46 door on the FIPS mesh.
///
/// It is not a relay. It listens on loopback only, and the FIPS node exports
/// it as this signer's mesh port, so a NIP-46 client reaches it through its
/// own FIPS node with no relay in between. It speaks the few NIP-01 messages a
/// NIP-46 client sends (REQ, EVENT, CLOSE), so clients keep their library:
/// - EVENT: only kind:24133 addressed (`p`) to an account on this phone is
///   taken, and goes straight to `LightSigner`. Anything else is refused.
/// - REQ: only gets this signer's own answers, as they are made.
/// Nothing is stored or forwarded. Answers no subscription took yet are held
/// for `bufferTTL`, so a client that reconnects mid-request still gets them.
nonisolated final class FipsBunkerDoor: @unchecked Sendable {
    static let shared = FipsBunkerDoor()

    static let maxConnections = 32
    static let maxSubsPerConnection = 20
    static let maxMessageBytes = 512 * 1024
    static let bufferTTL: TimeInterval = 120
    static let maxBuffered = 64

    private let queue = DispatchQueue(label: "dev.nostr.clave.fips-door")
    private var listener: NWListener?
    private var conns: [ObjectIdentifier: Conn] = [:]
    private var held: [(at: Date, event: [String: Any])] = []
    private var boundPort: UInt16 = 0

    /// Requests taken, for the Settings row.
    private(set) var requestsTaken = 0

    private final class Conn {
        let nw: NWConnection
        var subs: [String: [[String: Any]]] = [:]
        init(_ nw: NWConnection) { self.nw = nw }
    }

    var port: UInt16 { queue.sync { boundPort } }

    /// Binds 127.0.0.1 on a free port. Returns the port; an already-running
    /// door returns its port.
    func start() async throws -> UInt16 {
        if let p = queue.sync(execute: { listener != nil ? boundPort : nil }), p != 0 { return p }
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = Self.maxMessageBytes
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            var resumed = false
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let p = l.port?.rawValue ?? 0
                    self.boundPort = p
                    logger.notice("[door] listening on 127.0.0.1:\(p, privacy: .public)")
                    if !resumed { resumed = true; cont.resume(returning: p) }
                case .failed(let e):
                    logger.error("[door] failed: \(e.localizedDescription, privacy: .public)")
                    self.listener = nil
                    self.boundPort = 0
                    if !resumed { resumed = true; cont.resume(throwing: e) }
                case .cancelled:
                    self.listener = nil
                    self.boundPort = 0
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            queue.sync { listener = l }
            l.start(queue: queue)
        }
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for c in conns.values { c.nw.cancel() }
            conns.removeAll()
            held.removeAll()
            boundPort = 0
        }
    }

    // MARK: - Connections (on `queue`)

    private func accept(_ nw: NWConnection) {
        guard conns.count < Self.maxConnections else {
            logger.warning("[door] full, refusing a connection")
            nw.cancel()
            return
        }
        let c = Conn(nw)
        conns[ObjectIdentifier(c)] = c
        nw.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .failed, .cancelled: self.conns[ObjectIdentifier(c)] = nil
            default: break
            }
        }
        nw.start(queue: queue)
        receive(c)
    }

    private func receive(_ c: Conn) {
        c.nw.receiveMessage { [weak self, weak c] data, _, _, error in
            guard let self, let c else { return }
            if let data, !data.isEmpty { self.handle(data, from: c) }
            if error == nil, self.conns[ObjectIdentifier(c)] != nil { self.receive(c) }
            else { c.nw.cancel(); self.conns[ObjectIdentifier(c)] = nil }
        }
    }

    private func send(_ msg: [Any], to c: Conn) {
        guard let data = try? JSONSerialization.data(withJSONObject: msg, options: [.withoutEscapingSlashes]) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "nip01", metadata: [meta])
        c.nw.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
    }

    private func handle(_ data: Data, from c: Conn) {
        guard let msg = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let verb = msg.first as? String else {
            send(["NOTICE", "invalid: not a NIP-01 message"], to: c)
            return
        }
        switch verb {
        case "REQ":
            guard msg.count >= 2, let sub = msg[1] as? String, !sub.isEmpty, sub.count <= 64 else {
                send(["NOTICE", "invalid: REQ"], to: c); return
            }
            if c.subs[sub] == nil, c.subs.count >= Self.maxSubsPerConnection {
                send(["CLOSED", sub, "error: too many subscriptions"], to: c); return
            }
            let filters = msg.dropFirst(2).compactMap { $0 as? [String: Any] }
            c.subs[sub] = filters
            send(["EOSE", sub], to: c)
            replayHeld(sub: sub, filters: filters, to: c)
        case "CLOSE":
            if msg.count >= 2, let sub = msg[1] as? String { c.subs[sub] = nil }
        case "EVENT":
            guard msg.count >= 2, let ev = msg[1] as? [String: Any] else {
                send(["NOTICE", "invalid: EVENT"], to: c); return
            }
            take(ev, from: c)
        case "AUTH":
            // Nothing here is gated by relay AUTH; NIP-46 encryption is the gate.
            if msg.count >= 2, let ev = msg[1] as? [String: Any], let id = ev["id"] as? String {
                send(["OK", id, true, ""], to: c)
            }
        default:
            send(["NOTICE", "unsupported: \(verb.prefix(16))"], to: c)
        }
    }

    /// A kind:24133 request for an account on this phone goes to the signer.
    private func take(_ ev: [String: Any], from c: Conn) {
        let id = ev["id"] as? String ?? ""
        let kind = (ev["kind"] as? Int) ?? (ev["kind"] as? NSNumber)?.intValue ?? -1
        guard kind == 24133 else {
            send(["OK", id, false, "blocked: this is a NIP-46 signer, not a relay"], to: c); return
        }
        let target = Self.pTags(ev).first { SharedKeychain.loadNsec(for: $0) != nil }
        guard let target else {
            send(["OK", id, false, "blocked: not addressed to a signer on this phone"], to: c); return
        }
        send(["OK", id, true, ""], to: c)
        requestsTaken += 1
        Task.detached(priority: .userInitiated) {
            await FipsDoorDispatch.process(ev, signerPubkey: target)
        }
    }

    // MARK: - Answers

    /// Hands a signed answer to every subscription that wants it; held for a
    /// reconnecting client when none does. True when sent or held.
    func deliver(_ event: [String: Any]) async -> Bool {
        queue.sync {
            var sent = false
            for c in conns.values {
                for (sub, filters) in c.subs where Self.matches(event, filters) {
                    send(["EVENT", sub, event], to: c)
                    sent = true
                }
            }
            if !sent {
                held.removeAll { Date().timeIntervalSince($0.at) > Self.bufferTTL }
                held.append((Date(), event))
                if held.count > Self.maxBuffered { held.removeFirst(held.count - Self.maxBuffered) }
            }
            return true
        }
    }

    private func replayHeld(sub: String, filters: [[String: Any]], to c: Conn) {
        held.removeAll { Date().timeIntervalSince($0.at) > Self.bufferTTL }
        var left: [(at: Date, event: [String: Any])] = []
        for h in held {
            if Self.matches(h.event, filters) { send(["EVENT", sub, h.event], to: c) } else { left.append(h) }
        }
        held = left
    }

    // MARK: - Pure helpers

    static func pTags(_ ev: [String: Any]) -> [String] {
        (ev["tags"] as? [[Any]] ?? []).compactMap { t in
            guard t.count >= 2, t[0] as? String == "p", let v = t[1] as? String else { return nil }
            return v.lowercased()
        }
    }

    /// NIP-01 filter match on the fields a NIP-46 client uses.
    static func matches(_ ev: [String: Any], _ filters: [[String: Any]]) -> Bool {
        filters.contains { f in
            if let kinds = f["kinds"] as? [Any] {
                let k = (ev["kind"] as? Int) ?? -1
                if !kinds.contains(where: { ($0 as? Int) == k }) { return false }
            }
            if let authors = f["authors"] as? [String], !authors.contains(ev["pubkey"] as? String ?? "") { return false }
            if let ids = f["ids"] as? [String], !ids.contains(ev["id"] as? String ?? "") { return false }
            if let ps = f["#p"] as? [String] {
                let have = Set(pTags(ev))
                if !ps.contains(where: { have.contains($0.lowercased()) }) { return false }
            }
            if let since = (f["since"] as? Int) ?? (f["since"] as? Double).map(Int.init) {
                let at = (ev["created_at"] as? Int) ?? 0
                // A held answer can predate a fresh REQ's "since now": allow a minute.
                if at < since - 60 { return false }
            }
            return true
        }
    }
}
