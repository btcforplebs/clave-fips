import XCTest
@testable import Clave

/// Home's FIPS status follows the Node check that keeps Show QR blank.
@MainActor
final class FipsHomeStatusTests: XCTestCase {

    func testRunningNode_isConnected() {
        let s = FipsHomeStatus(.running)
        XCTAssertEqual(s, .connected)
        XCTAssertEqual(s.title, "Connected to FIPS")
        XCTAssertFalse(s.showsGetNode)
    }

    func testNodeOffOrFailed_isNotRunning_withGetNode() {
        for state: FipsSignerNode.State in [.off, .failed("FIPS Node is off. Turn it on to sign."),
                                            .failed("FIPS Node isn't running. Install it and turn it on to sign.")] {
            let s = FipsHomeStatus(state)
            XCTAssertEqual(s, .notRunning, "\(state)")
            XCTAssertEqual(s.title, "FIPS Node not running")
            XCTAssertTrue(s.showsGetNode)
        }
    }

    func testStarting_isChecking_withoutGetNode() {
        let s = FipsHomeStatus(.starting)
        XCTAssertEqual(s, .checking)
        XCTAssertFalse(s.showsGetNode)
    }

    func testGetNodeButton_opensFipsNodePublicBeta() {
        XCTAssertEqual(FipsHomeStatus.getNodeTitle, "Get FIPS Node (TestFlight)")
        XCTAssertEqual(FipsHomeStatus.getNodeURL.absoluteString, "https://testflight.apple.com/join/9tkbwKw8")
    }

    /// Same source as Show QR: no link exactly when Home says not connected.
    func testAgreesWithShowQR() {
        let states: [FipsSignerNode.State] = [.off, .starting, .running, .failed("x")]
        for state in states {
            XCTAssertEqual(FipsHomeStatus(state) == .connected, state == .running)
        }
    }
}
