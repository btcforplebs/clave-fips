import XCTest
// One source for both builds: the app's ClaveTests and the package's
// ClaveSignerKitTests (a symlink here until the package is deleted, M4).
#if canImport(ClaveSignerKit)
@testable import ClaveSignerKit
#else
@testable import Clave
#endif

final class HostRulesTests: XCTestCase {
    func testNodeKeyMayNeverBeAnAccountKey() {
        let a = String(repeating: "ab", count: 32)
        XCTAssertTrue(ClaveSignerHost.nodeKeyClashes(nodeHex: a, accounts: ["00", a.uppercased()]))
        XCTAssertFalse(ClaveSignerHost.nodeKeyClashes(nodeHex: a, accounts: [String(repeating: "cd", count: 32)]))
        XCTAssertFalse(ClaveSignerHost.nodeKeyClashes(nodeHex: a, accounts: []))
    }

    func testStartRefusesAnUnreadableNodeNpub() async {
        do {
            _ = try await ClaveSignerHost.shared.start(nodeNpub: "npub1nope")
            XCTFail("started on a bad npub")
        } catch ClaveSignerHost.StartError.badNodeNpub {
        } catch {
            XCTFail("wrong error \(error)")
        }
    }

    func testMeshPortMatchesThePairingLink() {
        XCTAssertEqual(ClaveSignerHost.meshPort, 4846)
    }
}
