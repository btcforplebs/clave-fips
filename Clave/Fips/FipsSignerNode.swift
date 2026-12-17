import Foundation
import Observation
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "fips-node")

/// The phone's FIPS node, as Clave sees it. Clave runs no node of its own:
/// the FIPS Node app's tunnel runs the node, and the signer runs inside that
/// tunnel as a service on mesh TCP 4846 (ClaveSignerKit), so it answers
/// while the phone is locked and Clave is closed.
///
/// What is left here:
/// - Ask FIPS Node (its bridge, UDP 127.0.0.1:4240, `docs/BRIDGE_CONTRACT.md`
///   in fips-apple) whether it runs and what its node npub is, for the link.
/// - Replies Clave signs itself (a request approved on screen) go to the
///   tunnel's door through `FipsOutbox`.
/// - The tunnel's "a request waits for a tap" signal refreshes the list.
/// The node key never comes here; the nsec never goes to the node's API.
@MainActor
@Observable
final class FipsSignerNode {
    static let shared = FipsSignerNode()

    enum State: Equatable { case off, starting, running, failed(String) }

    private(set) var state: State = .off
    private(set) var nodeNpub: String = ""

    private var wired = false
    private var poll: Task<Void, Never>?

    /// Idempotent: wire the outbox and the pending signal, then keep the
    /// node's status fresh while the app runs.
    func start() async {
        if !wired {
            wired = true
            FipsResponseRoute.setDeliver { FipsOutbox.post($0) }
            SharedSignal.observe(SharedSignal.pending) {
                Task { @MainActor in
                    NotificationCenter.default.post(name: .pendingRequestsUpdated, object: nil)
                }
            }
        }
        if state == .off { state = .starting }
        await refresh()
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                await self?.refresh()
            }
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
    }

    func refresh() async {
        #if DEBUG
        // Design stills: the simulator has no FIPS Node, so stand one in.
        // MESHIGN_MOCK_FIPS=stopped|unreachable shows the node-off states.
        let env = ProcessInfo.processInfo.environment
        if env["MESHIGN_STILL"] != nil {
            switch env["MESHIGN_MOCK_FIPS"] ?? "running" {
            case "stopped": state = .failed("FIPS Node is off. Turn it on to sign.")
            case "unreachable": state = .failed("FIPS Node isn't running. Install it and turn it on to sign.")
            default:
                nodeNpub = MockFipsStatusSource.nodeNpub
                state = .running
            }
            return
        }
        #endif
        let st = await Task.detached { FipsNodeBridge.status() }.value
        switch st {
        case .some(let s) where s.running && !s.npub.isEmpty:
            if nodeNpub != s.npub { logger.notice("[node] FIPS Node \(s.npub.prefix(16), privacy: .public)") }
            nodeNpub = s.npub
            state = .running
        case .some:
            state = .failed("FIPS Node is off. Turn it on to sign.")
        case .none:
            state = .failed("FIPS Node isn't running. Install it and turn it on to sign.")
        }
    }

    /// The pairing link for `signerPubkey`, or nil until FIPS Node is up.
    func bunkerURI(signerPubkey: String, secret: String) -> String? {
        guard state == .running else { return nil }
        return FipsPairing.bunkerURI(signerPubkey: signerPubkey, nodeNpub: nodeNpub, secret: secret)
    }
}

/// The FIPS Node bridge's `status` op: one UDP datagram to 127.0.0.1:4240.
/// No reply within about a second means FIPS Node is not running.
nonisolated enum FipsNodeBridge {
    struct Status { let running: Bool; let npub: String }

    static let port: UInt16 = 4240

    static func status(timeout: TimeInterval = 1) -> Status? {
        let req = #"{"v":1,"op":"status","app":"Meshign"}"#
        guard let reply = ask(Data(req.utf8), timeout: timeout),
              let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any],
              json["ok"] as? String == "status" else { return nil }
        return Status(running: json["running"] as? Bool ?? false, npub: json["npub"] as? String ?? "")
    }

    private static func ask(_ data: Data, timeout: TimeInterval) -> Data? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let sent = data.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == data.count else { return nil }
        var buf = [UInt8](repeating: 0, count: 9216)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { return nil }
        return Data(buf[0..<n])
    }
}
