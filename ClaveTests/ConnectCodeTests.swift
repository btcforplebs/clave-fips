import XCTest
@testable import Clave

/// Connect › Scan / Paste: what a code is. Relay codes are never accepted.
final class ConnectCodeTests: XCTestCase {
    func testClassifiesCodes() {
        XCTAssertEqual(ConnectCode("nostrconnect://abc?relay=wss%3A%2F%2Fr&secret=s"), .nostrconnect)
        XCTAssertEqual(ConnectCode("  NOSTRCONNECT://abc  "), .nostrconnect)
        XCTAssertEqual(ConnectCode("bunker://abc?relay=wss://relay.example&secret=s"), .relayBunker)
        XCTAssertEqual(ConnectCode("bunker://abc?fips=npub1x&fips_port=4846&secret=s"), .fipsSignerLink)
        XCTAssertEqual(ConnectCode("https://example.com"), .unknown)
        XCTAssertEqual(ConnectCode(""), .unknown)
    }

    func testRelayCodesSayFipsOnly() {
        for code in [ConnectCode.nostrconnect, .relayBunker] {
            XCTAssertTrue(code.message.contains("FIPS only"))
        }
    }

    func testTabsHaveNoDiscover() {
        XCTAssertEqual(MainTab.allCases.map(\.title), ["Home", "Connect", "Apps", "Mesh", "Settings"])
    }
}
