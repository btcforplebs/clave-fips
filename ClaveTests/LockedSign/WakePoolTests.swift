import XCTest
@testable import Clave

/// Gate G2: a pool of 20 parked waits, refilled from the background only when
/// fewer than 6 are left (spike T8/T10).
final class FakeSlots: WakeSlots, @unchecked Sendable {
    let count: Int
    private let lock = NSLock()
    private var parked: [Bool]
    private(set) var parkCalls: [Int] = []

    init(count: Int = WakePool.size, parked: Int = 0) {
        self.count = count
        self.parked = (0..<count).map { $0 < parked }
    }

    var parkedCount: Int { lock.withLock { parked.filter { $0 }.count } }
    func fire(_ n: Int) { lock.withLock { var k = n; for i in parked.indices where parked[i] && k > 0 { parked[i] = false; k -= 1 } } }

    func isParked(_ i: Int, _ done: @escaping @Sendable (Bool) -> Void) {
        let p = lock.withLock { parked[i] }
        DispatchQueue.global().async { done(p) }
    }

    func park(_ i: Int) { lock.withLock { parked[i] = true; parkCalls.append(i) } }
    func cancelAll() { lock.withLock { parked = parked.map { _ in false } } }
}

@MainActor
final class WakePoolTests: XCTestCase {
    func testThePoolIsTwentyAndRefillsUnderSix() {
        XCTAssertEqual(WakePool.size, 20)
        XCTAssertEqual(WakePool.low, 6)
    }

    func testForegroundFillsEveryEmptySlot() {
        let parked = (0..<20).map { $0 < 17 }
        XCTAssertEqual(WakePool.plan(parked: parked, foreground: true), [17, 18, 19])
    }

    func testBackgroundLeavesAPoolOfSixOrMoreAlone() {
        for have in [6, 7, 19, 20] {
            let parked = (0..<20).map { $0 < have }
            XCTAssertEqual(WakePool.plan(parked: parked, foreground: false), [], "refilled at \(have) left")
        }
    }

    func testBackgroundRefillsTheWholePoolUnderSix() {
        for have in [0, 1, 5] {
            let parked = (0..<20).map { $0 < have }
            XCTAssertEqual(WakePool.plan(parked: parked, foreground: false), Array(have..<20), "at \(have) left")
        }
    }

    private func refill(_ pool: WakePool, foreground: Bool) async -> (Int, Int) {
        await withCheckedContinuation { k in pool.refill(foreground: foreground) { k.resume(returning: ($0, $1)) } }
    }

    func testAPoolDrainedByWakesComesBackToTwenty() async {
        let slots = FakeSlots()
        let pool = WakePool(slots: slots)
        var r = await refill(pool, foreground: true)
        XCTAssertEqual(r.0, 0); XCTAssertEqual(r.1, 20)
        XCTAssertEqual(slots.parkedCount, 20)

        // Locked: wakes use up slots; nothing is added while 6 or more remain.
        slots.fire(14)
        r = await refill(pool, foreground: false)
        XCTAssertEqual(r.0, 6); XCTAssertEqual(r.1, 0)
        XCTAssertEqual(slots.parkedCount, 6)

        // One more wake: 5 left, the background refill tops up to 20.
        slots.fire(1)
        r = await refill(pool, foreground: false)
        XCTAssertEqual(r.0, 5); XCTAssertEqual(r.1, 15)
        XCTAssertEqual(slots.parkedCount, 20)
    }

    func testOneRefillAtATime() async {
        let slots = FakeSlots()
        let pool = WakePool(slots: slots)
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            pool.refill(foreground: true) { _, _ in k.resume() }
            pool.refill(foreground: true) // while the first is asking: dropped
        }
        // Each slot is parked exactly once: no slot gets two downloads.
        XCTAssertEqual(slots.parkCalls.sorted(), Array(0..<20))
    }
}
