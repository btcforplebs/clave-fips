import XCTest
@testable import Clave

/// The Apps tab: the current key's paired apps, and the FIPS apps to try.
@MainActor
final class AppsTabTests: XCTestCase {

    private let me = String(repeating: "11", count: 32)
    private let other = String(repeating: "22", count: 32)

    private func perms(_ client: String, signer: String, name: String?, trust: TrustLevel = .medium,
                       lastSeen: Double) -> ClientPermissions {
        ClientPermissions(pubkey: client, trustLevel: trust, kindOverrides: [:],
                          methodPermissions: ClientPermissions.defaultMethodPermissions,
                          name: name, connectedAt: 0, lastSeen: lastSeen, requestCount: 0,
                          signerPubkeyHex: signer)
    }

    func testTabSitsBetweenConnectAndMesh() {
        XCTAssertEqual(MainTab.allCases, [.home, .connect, .apps, .mesh, .settings])
        XCTAssertEqual(MainTab.apps.title, "Apps")
    }

    func testConnectedApps_onlyCurrentKey_newestFirst() {
        let all = [
            perms("aa", signer: me, name: "Old", lastSeen: 10),
            perms("bb", signer: other, name: "Someone else's", lastSeen: 99),
            perms("cc", signer: me, name: "New", trust: .low, lastSeen: 50),
        ]
        let apps = AppsModel.connectedApps(all, signer: me)
        XCTAssertEqual(apps.map(\.name), ["New", "Old"])
        XCTAssertEqual(apps.first?.trust, .low)
        XCTAssertEqual(apps.first?.pubkey, "cc")
    }

    func testConnectedApps_noneForKey_isEmpty() {
        XCTAssertTrue(AppsModel.connectedApps([perms("aa", signer: other, name: "X", lastSeen: 1)], signer: me).isEmpty)
    }

    func testUnnamedApp_getsShortPubkeyName() {
        let pk = "abcdef0123456789"
        XCTAssertEqual(AppsModel.displayName(nil, pubkey: pk), "App …456789")
        XCTAssertEqual(AppsModel.displayName("  ", pubkey: pk), "App …456789")
        XCTAssertEqual(AppsModel.displayName("Coracle", pubkey: pk), "Coracle")
    }

    func testTrustSummaryCoversEveryLevel() {
        XCTAssertEqual(Set(TrustLevel.allCases.map(AppsModel.trustSummary)).count, TrustLevel.allCases.count)
        XCTAssertEqual(AppsModel.trustSummary(.low), "Asks every time")
    }

    func testExplore_nostrVaultAndFipsNode_withTestFlightLinks() {
        let explore = AppsModel.explore
        XCTAssertEqual(explore.map(\.name), ["Nostr Vault", "FIPS Node"])
        XCTAssertEqual(explore[0].url.absoluteString, "https://testflight.apple.com/join/kN3zE1H1")
        // FIPS Node uses the same public-beta link as Home's Get FIPS Node.
        XCTAssertEqual(explore[1].url, FipsHomeStatus.getNodeURL)
        XCTAssertEqual(explore[1].url.absoluteString, "https://testflight.apple.com/join/9tkbwKw8")
        for app in explore {
            XCTAssertFalse(app.line.isEmpty)
            XCTAssertEqual(app.url.host, "testflight.apple.com")
        }
    }
}
