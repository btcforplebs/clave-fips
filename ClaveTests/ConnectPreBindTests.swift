import XCTest
@testable import Clave

/// Connect › Scan / Paste: the spec's pre-bind link (§1.1,
/// `meshign://connect?client=<hex>`) is the one code accepted. Allow stores
/// that client's permission; relay links and junk are refused.
final class ConnectPreBindTests: XCTestCase {

    let signer = String(repeating: "ab", count: 32)
    let client = String(repeating: "c1", count: 32)

    override func setUp() { super.setUp(); wipe() }
    override func tearDown() { wipe(); super.tearDown() }

    private func wipe() {
        for k in [SharedConstants.connectedClientsKey, SharedConstants.clientPermissionsKey] {
            SharedConstants.sharedDefaults.removeObject(forKey: k)
        }
    }

    // MARK: - Accepts a pre-bind link

    func testAcceptsPreBindLinkAndStoresClientPermission() throws {
        let raw = "  meshign://connect?client=\(client.uppercased())&name=Nostr%20Vault&return=nostrvault://signer "
        guard case .preBind(let link) = ConnectCode(raw) else { return XCTFail("pre-bind link not accepted") }
        XCTAssertTrue(ConnectCode(raw).isAccepted)
        XCTAssertEqual(link.client, client, "client key is normalized to lowercase hex")
        XCTAssertEqual(link.name, "Nostr Vault")
        XCTAssertEqual(link.label, "An app that calls itself \"Nostr Vault\"")

        // Nothing is stored before Allow.
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: client))

        XCTAssertEqual(link.allow(signer: signer), .allowed)
        let perms = try XCTUnwrap(SharedStorage.getClientPermissions(signer: signer, client: client))
        XCTAssertEqual(perms.trustLevel, .medium)
        XCTAssertEqual(perms.methodPermissions, ClientPermissions.defaultMethodPermissions)
        XCTAssertEqual(perms.name, "Nostr Vault")
        let row = try XCTUnwrap(SharedStorage.getConnectedClients(for: signer).first { $0.pubkey == client })
        XCTAssertEqual(row.relayUrls, [], "a pre-bound client reaches Meshign over FIPS, never relays")

        // Only for that signer: another account is not bound.
        XCTAssertNil(SharedStorage.getClientPermissions(signer: String(repeating: "cd", count: 32), client: client))
    }

    func testSecondAllowKeepsExistingRow() throws {
        let link = try XCTUnwrap(PreBindLink("meshign://connect?client=\(client)&name=First"))
        XCTAssertEqual(link.allow(signer: signer), .allowed)
        var perms = try XCTUnwrap(SharedStorage.getClientPermissions(signer: signer, client: client))
        perms.name = "Renamed"
        SharedStorage.saveClientPermissions(perms)

        let again = try XCTUnwrap(PreBindLink("meshign://connect?client=\(client)&name=Other"))
        XCTAssertEqual(again.allow(signer: signer), .alreadyAllowed)
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: client)?.name, "Renamed")
        XCTAssertEqual(SharedStorage.getConnectedClients(for: signer).count, 1)
    }

    func testCapReachedStoresNothing() throws {
        for i in 0..<Account.maxClientsPerAccount {
            SharedStorage.setClientRelayUrls(pubkey: "other\(i)", relayUrls: [], signer: signer)
        }
        let link = try XCTUnwrap(PreBindLink("meshign://connect?client=\(client)"))
        XCTAssertEqual(link.allow(signer: signer), .capReached)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: client))
        XCTAssertEqual(link.label, "An app")
    }

    // MARK: - Refuses relay links

    func testRefusesRelayLinks() {
        let relayLinks = [
            "nostrconnect://\(client)?relay=wss%3A%2F%2Frelay.example&secret=s",
            "bunker://\(signer)?relay=wss://relay.example&secret=s",
            "meshign://connect?client=\(client)&relay=wss://relay.example",
        ]
        for raw in relayLinks {
            let code = ConnectCode(raw)
            XCTAssertFalse(code.isAccepted, raw)
            XCTAssertNil(PreBindLink(raw), raw)
            XCTAssertTrue(code.message.contains("FIPS only"), raw)
        }
    }

    // MARK: - Refuses junk

    func testRefusesJunk() {
        let junk = [
            "",
            "hello",
            "https://example.com/connect?client=\(client)",
            "meshign://connect",
            "meshign://connect?client=",
            "meshign://connect?client=\(client.prefix(63))",
            "meshign://connect?client=\(client)00",
            "meshign://connect?client=\(String(repeating: "zz", count: 32))",
            "meshign://connect?client=\(String(repeating: "\u{FF10}", count: 64))", // fullwidth 0s
            "meshign://connect?client=\(String(repeating: "\u{0660}", count: 64))", // Arabic-Indic 0s
            "meshign://connect?client=\(String(repeating: "%EF%BC%90", count: 64))", // fullwidth 0s, percent-encoded
            "meshign://connect?client=\(client)&client=\(signer)",
            "meshign://pair?client=\(client)",
            "meshign://connect/extra?client=\(client)",
            "bunker://\(signer)?fips=npub1x&fips_port=4846&secret=s",
        ]
        for raw in junk {
            XCTAssertFalse(ConnectCode(raw).isAccepted, raw)
            XCTAssertNil(PreBindLink(raw), raw)
        }
        XCTAssertEqual(ConnectCode("hello"), .unknown)
    }

    func testNameIsCleaned() throws {
        let link = try XCTUnwrap(PreBindLink("meshign://connect?client=\(client)&name=%20Evil%0A%0DApp\(String(repeating: "x", count: 60))"))
        XCTAssertEqual(link.name?.count, 40)
        XCTAssertFalse(link.name!.contains("\n"))
        XCTAssertNil(try XCTUnwrap(PreBindLink("meshign://connect?client=\(client)&name=%20%0A")).name)
    }
}
