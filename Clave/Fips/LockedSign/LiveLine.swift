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

    /// Seams for tests; the app uses UIApplication.
    var background: () -> Bool = { UIApplication.shared.applicationState != .active }
    var beginTask: (@escaping () -> Void) -> UIBackgroundTaskIdentifier = { done in
        UIApplication.shared.beginBackgroundTask(withName: "meshign-live-line", expirationHandler: done)
    }
    var endTask: (UIBackgroundTaskIdentifier) -> Void = { UIApplication.shared.endBackgroundTask($0) }
    /// Whether background time is held now.
    var holdsBackgroundTime: Bool { bg != .invalid }

    var isOpen: Bool { conn != nil }

    /// Opens the line if none is open (foreground: keeps a working line).
    func open(_ reg: ParkWire.Registration) {
        guard conn == nil else { return }
        connect(reg)
    }

    /// On a wake: always a new connection. A line object left from before
    /// Meshign was suspended looks open but the node has dropped it, so it
    /// is closed first and nothing is written to it again.
    func reopen(_ reg: ParkWire.Registration) {
        if conn != nil { close("wake: fresh line", keepBackgroundTime: true) }
        connect(reg)
    }

    /// Number of connections made, for tests.
    private(set) var connects = 0

    private func connect(_ reg: ParkWire.Registration) {
        guard let port = NWEndpoint.Port(rawValue: reg.port) else { return }
        connects += 1
        // Not active (a wake relaunches Meshign in the background, or it is
        // still inactive): the sign and its reply run under background time,
        // held until iOS ends it, the line closes, or Meshign is foregrounded.
        if background() && bg == .invalid {
            bg = beginTask { [weak self] in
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
        if bg != .invalid { endTask(bg); bg = .invalid }
    }

    /// `keepBackgroundTime`: a reopen on a wake keeps the time it runs under.
    func close(_ why: String, keepBackgroundTime: Bool = false) {
        guard conn != nil || bg != .invalid else { return }
        logger.notice("[live] closed: \(why, privacy: .public)")
        hb?.invalidate(); hb = nil
        let c = conn
        conn = nil
        ready = false
        outbox = []
        buffer = Data()
        c?.cancel()
        if bg != .invalid && !keepBackgroundTime { endTask(bg); bg = .invalid }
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
