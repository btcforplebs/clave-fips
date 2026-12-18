import XCTest
@testable import Clave

/// Connect › Scan / Paste: the spec's pre-bind link (§1.1,
/// `meshign://connect?client=<hex>`) is the one code accepted. Allow binds
/// the secret to that client (pending, no grant); relay links and junk are refused.
final class ConnectPreBindTests: XCTestCase {

    let signer = String(repeating: "ab", count: 32)
    let client = String(repeating: "c1", count: 32)

    override func setUp() { super.setUp(); wipe() }
    override func tearDown() { wipe(); super.tearDown() }

    private func wipe() {
        for k in [SharedConstants.connectedClientsKey, SharedConstants.clientPermissionsKey,
                  SharedConstants.bunkerSecretsKey, "bunkerSecretsIssuedAt", "fipsPreBinds"] {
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
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))

        // Allow pre-binds (§1.1): a pending {client, secret, expiry}, no grant.
        XCTAssertEqual(link.allow(signer: signer), .allowed)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: client),
                     "no permission until that client connects with the secret")
        let bind = try XCTUnwrap(SharedStorage.pendingPreBind(for: signer))
        XCTAssertEqual(bind.client, client)
        XCTAssertEqual(bind.secret, SharedStorage.getBunkerSecret(for: signer))

        // Only for that signer: another account is not bound.
        XCTAssertNil(SharedStorage.pendingPreBind(for: String(repeating: "cd", count: 32)))
    }

    func testAllowKeepsExistingPairing() throws {
        let secret = SharedStorage.getBunkerSecret(for: signer)
        XCTAssertEqual(LightSigner.connectGate(providedSecret: secret, signer: signer, client: client,
                                               metadata: .init(name: "First", url: nil, imageURL: nil)),
                       .paired(isNew: true))
        var perms = try XCTUnwrap(SharedStorage.getClientPermissions(signer: signer, client: client))
        perms.name = "Renamed"
        SharedStorage.saveClientPermissions(perms)

        let again = try XCTUnwrap(PreBindLink("meshign://connect?client=\(client)&name=Other"))
        XCTAssertEqual(again.allow(signer: signer), .alreadyAllowed)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))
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
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))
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
