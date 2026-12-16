import Foundation
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "signer-host")

/// Clave FIPS's signer as a service on the phone's one FIPS node.
///
/// The FIPS Node tunnel starts it after its node is up, then serves mesh TCP
/// `meshPort` from the returned loopback port (`FipsNodeServe`). From there it
/// is Clave's own door and signer:
/// - A kind:24133 request for an account on this phone is checked against
///   that client's permissions and signed here, while the phone is locked;
///   one that needs a tap is queued for the Clave app (`SharedSignal.pending`).
/// - Replies the app signs later come back through `FipsOutbox`.
///
/// The keys stay apart: the tunnel hands the node key to the engine and
/// never to this; this reads an account nsec from the shared Keychain group
/// once per request (`FipsDoorDispatch`) and never hands it on. Nothing the
/// engine sees but door bytes, which are NIP-44 ciphertext.
public final class ClaveSignerHost: @unchecked Sendable {
    public static let shared = ClaveSignerHost()

    /// The signer's mesh port (`nip46.signer`), as Clave's pairing link says.
    public static let meshPort: UInt16 = 4846

    public enum StartError: Error, LocalizedError {
        /// The node's key is one of the signer's account keys: refuse to run.
        case nodeKeyIsAnAccount
        case badNodeNpub
        case door(String)

        public var errorDescription: String? {
            switch self {
            case .nodeKeyIsAnAccount: return "The node key is a signer account key. The signer stays off."
            case .badNodeNpub: return "The node npub can't be read."
            case .door(let m): return "The signer door did not open: \(m)"
            }
        }
    }

    private let lock = NSLock()
    private var observing = false
    private var running = false

    /// Accounts this phone signs for (pubkey hex), from the shared Keychain.
    public var accountPubkeys: [String] { SharedKeychain.listAllPubkeys() }

    /// Requests taken by the door since start (status rows).
    public var requestsTaken: Int { FipsBunkerDoor.shared.requestsTaken }

    /// Open the door on 127.0.0.1 (a free port, returned). `nodeNpub` is the
    /// node this runs on: if its key is one of the accounts, nothing starts.
    public func start(nodeNpub: String) async throws -> UInt16 {
        guard let dec = try? Bech32.decode(nodeNpub), dec.hrp == "npub", dec.data.count == 32 else {
            throw StartError.badNodeNpub
        }
        let nodeHex = dec.data.map { String(format: "%02x", $0) }.joined()
        if Self.nodeKeyClashes(nodeHex: nodeHex, accounts: accountPubkeys) {
            logger.error("[host] node key equals an account key: signer stays off")
            throw StartError.nodeKeyIsAnAccount
        }
        FipsResponseRoute.setDeliver { await FipsBunkerDoor.shared.deliver($0) }
        FipsDoorDispatch.onResult = { result in
            if result?.status == "pending" { SharedSignal.post(SharedSignal.pending) }
        }
        let first = locked { () -> Bool in
            let f = !observing
            observing = true
            running = true
            return f
        }
        if first {
            // Replies the app signed after a tap: hand them to the door, on
            // the app's signal and, in case one was missed, on each connection.
            SharedSignal.observe(SharedSignal.outbox) { [weak self] in self?.flushOutbox() }
            FipsBunkerDoor.onConnect = { [weak self] in self?.flushOutbox() }
        }
        let port: UInt16
        do {
            port = try await FipsBunkerDoor.shared.start()
        } catch {
            throw StartError.door(error.localizedDescription)
        }
        flushOutbox()
        logger.notice("[host] signer door on 127.0.0.1:\(port, privacy: .public), \(self.accountPubkeys.count, privacy: .public) account(s)")
        return port
    }

    public func stop() {
        locked { running = false }
        FipsBunkerDoor.shared.stop()
        FipsResponseRoute.setDeliver(nil)
    }

    private func locked<T>(_ f: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return f()
    }

    /// Pure: a node key may never be an account key.
    static func nodeKeyClashes(nodeHex: String, accounts: [String]) -> Bool {
        accounts.contains { $0.lowercased() == nodeHex.lowercased() }
    }

    private func flushOutbox() {
        let on = locked { running }
        guard on else { return }
        let replies = FipsOutbox.drain()
        guard !replies.isEmpty else { return }
        Task {
            for r in replies { _ = await FipsBunkerDoor.shared.deliver(r) }
            logger.notice("[host] delivered \(replies.count, privacy: .public) approved repl(ies)")
        }
    }
}
