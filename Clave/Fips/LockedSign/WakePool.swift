import Foundation

/// Parked waits: `size` background URLSession downloads, ONE per session,
/// each held open by FIPS Node until it has requests for Meshign.
///
/// Why this shape (spike T6–T10, RESEARCH/FIPS_IOS_WAKE_SPIKE_2026_12_18.md):
/// - A held download that the node answers wakes a suspended Meshign in about
///   0.1 s, or relaunches one the system killed.
/// - 20 tasks in ONE session never woke the app: iOS waits until the whole
///   session is done. One task per session does.
/// - A task created in the background starts only 130–160 s later, so the pool
///   is filled in the foreground and refilled from the background only when
///   it runs low (`low`), as a reserve.
nonisolated protocol WakeSlots: AnyObject, Sendable {
    var count: Int { get }
    /// Whether slot `i` has its download now.
    func isParked(_ i: Int, _ done: @escaping @Sendable (Bool) -> Void)
    /// Starts slot `i`'s download.
    func park(_ i: Int)
    /// Cancels every slot's download.
    func cancelAll()
}

@MainActor
final class WakePool {
    static let size = 20
    static let low = 6

    let slots: WakeSlots
    private var busy = false

    init(slots: WakeSlots) { self.slots = slots }

    /// Pure: which slots to fill, given which are parked now. In the
    /// foreground every empty slot; in the background only when fewer than
    /// `low` are left.
    nonisolated static func plan(parked: [Bool], foreground: Bool, low: Int = low) -> [Int] {
        let empty = parked.indices.filter { !parked[$0] }
        let have = parked.count - empty.count
        if !foreground && have >= low { return [] }
        return empty
    }

    /// After a node restart every parked download points at a dead port or
    /// token: cancel them all and park every slot again, in the background
    /// too (a background-made task starts late, but a stale one never works).
    func restart(done: ((Int) -> Void)? = nil) {
        slots.cancelAll()
        for i in 0..<slots.count { slots.park(i) }
        done?(slots.count)
    }

    /// Asks every slot, then fills per `plan`. `done(have, added)`.
    func refill(foreground: Bool, done: ((Int, Int) -> Void)? = nil) {
        let n = slots.count
        guard !busy, n > 0 else { return }
        busy = true
        var parked = Array(repeating: false, count: n)
        var left = n
        for i in 0..<n {
            slots.isParked(i) { p in
                Task { @MainActor in
                    parked[i] = p
                    left -= 1
                    guard left == 0 else { return }
                    let fill = Self.plan(parked: parked, foreground: foreground)
                    for k in fill { self.slots.park(k) }
                    self.busy = false
                    done?(parked.filter { $0 }.count, fill.count)
                }
            }
        }
    }
}
