import Foundation
import Network
import UIKit
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "locked-sign")

/// Meshign's line to FIPS Node's parked service while it is awake: the node
/// sends requests here instead of waking Meshign, and Meshign's replies go
/// back the same way.
///
/// - A heartbeat every 2 s. The node treats a line with no heartbeat for 5 s as
///   gone (a suspended app sends no FIN), and wakes a parked download instead.
/// - It closes ONLY when iOS ends the background time (the expiration handler)
///   or the socket fails. No "close early when little time is left": in spike
///   T10 later wakes got 3–4 s, and that rule killed the line on every one.
@MainActor
final class LiveLine {
    static let heartbeatSeconds: TimeInterval = 2

    private var conn: NWConnection?
    private var hb: Timer?
    private var bg: UIBackgroundTaskIdentifier = .invalid
    private var buffer = Data()
    private var outbox: [Data] = []
    private var ready = false

    var onLines: ((Data) -> Void)?
    var onClosed: (() -> Void)?

    var isOpen: Bool { conn != nil }

    func open(_ reg: ParkWire.Registration) {
        guard conn == nil, let port = NWEndpoint.Port(rawValue: reg.port) else { return }
        if UIApplication.shared.applicationState == .background {
            bg = UIApplication.shared.beginBackgroundTask(withName: "meshign-live-line") { [weak self] in
                MainActor.assumeIsolated { self?.close("background time ended") }
            }
        }
        let c = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        conn = c
        ready = false
        c.stateUpdateHandler = { [weak self] st in
            Task { @MainActor in
                guard let self, self.conn === c else { return }
                switch st {
                case .ready:
                    self.ready = true
                    self.write(ParkWire.hello(token: reg.token))
                    let queued = self.outbox
                    self.outbox = []
                    queued.forEach { self.write($0) }
                case .failed(let e): self.close("failed: \(e.localizedDescription)")
                case .cancelled: self.close("cancelled")
                default: break
                }
            }
        }
        c.start(queue: .main)
        read(c)
        hb = Timer.scheduledTimer(withTimeInterval: Self.heartbeatSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.send(ParkWire.heartbeat()) }
        }
        logger.notice("[live] open to :\(reg.port, privacy: .public)")
    }

    /// Sends now, or once the line is up.
    func send(_ line: Data) {
        guard conn != nil else { return }
        if ready { write(line) } else { outbox.append(line) }
    }

    /// When the app comes to the foreground: it no longer needs the
    /// background time, and the line stays.
    func foregrounded() {
        if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
    }

    func close(_ why: String) {
        guard conn != nil || bg != .invalid else { return }
        logger.notice("[live] closed: \(why, privacy: .public)")
        hb?.invalidate(); hb = nil
        let c = conn
        conn = nil
        ready = false
        outbox = []
        buffer = Data()
        c?.cancel()
        if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        onClosed?()
    }

    private func write(_ d: Data) {
        conn?.send(content: d, completion: .contentProcessed { _ in })
    }

    private func read(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, fin, err in
            Task { @MainActor in
                guard let self, self.conn === c else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    // A line with no end in sight: not the node's protocol.
                    if self.buffer.count > LockedSign.maxBodyBytes { self.close("line too long"); return }
                    if let nl = self.buffer.lastIndex(of: UInt8(ascii: "\n")) {
                        let whole = self.buffer[...nl]
                        self.buffer = Data(self.buffer[self.buffer.index(after: nl)...])
                        self.onLines?(Data(whole))
                    }
                }
                if fin || err != nil { self.close(fin ? "node closed it" : "read error"); return }
                self.read(c)
            }
        }
    }
}
