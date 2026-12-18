import XCTest
@testable import Clave

/// Same-phone handoff (spec §1.1): `meshign://connect?client=…&return=…`.
/// Only `nostrvault://signer` is a return; Allow pre-binds the client and the
/// return carries the secret bound to that client, which expires in 10 min
/// (Tron audit #3, #13).
@MainActor
final class ConnectHandoffTests: XCTestCase {

    let signer = String(repeating: "ab", count: 32)
    let client = String(repeating: "c1", count: 32)
    let other = String(repeating: "d2", count: 32)
    let node = "npub1fipsnodeexample"

    override func setUp() { super.setUp(); wipe() }
    override func tearDown() { wipe(); super.tearDown() }

    private func wipe() {
        for k in [SharedConstants.connectedClientsKey, SharedConstants.clientPermissionsKey,
                  SharedConstants.bunkerSecretsKey, "bunkerSecretsIssuedAt", "fipsPreBinds"] {
            SharedConstants.sharedDefaults.removeObject(forKey: k)
        }
    }

    private func url(_ s: String) -> URL { URL(string: s)! }
    private func handoffURL(client c: String? = nil, ret: String = "nostrvault://signer") -> URL {
        url("meshign://connect?client=\(c ?? client)&name=Nostr%20Vault&return=\(ret)")
    }

    /// The bunker link inside `nostrvault://signer?link=…`.
    private func bunker(in ret: URL) throws -> URLComponents {
        let outer = try XCTUnwrap(URLComponents(url: ret, resolvingAgainstBaseURL: false))
        XCTAssertEqual(outer.scheme, "nostrvault")
        XCTAssertEqual(outer.host, "signer")
        XCTAssertEqual(outer.queryItems?.count, 1, "only link=")
        let link = try XCTUnwrap(outer.queryItems?.first { $0.name == "link" }?.value)
        return try XCTUnwrap(URLComponents(string: link))
    }

    // MARK: - Router

    func testRoutesMeshignConnectEvenWhenFipsOnly() {
        let u = handoffURL()
        XCTAssertEqual(DeeplinkRouter.route(url: u, accountCount: 1, fipsOnly: true), .meshignConnect(u))
        XCTAssertEqual(DeeplinkRouter.route(url: u, accountCount: 0, fipsOnly: false), .meshignConnect(u))
    }

    func testRefusesEveryOtherReturn() {
        let bad = [
            "", // no return at all
            "&return=nostrvault://signer&return=nostrvault://signer", // repeated
            "&return=nostrvault://evil",
            "&return=nostrvault://signer/",
            "&return=nostrvault://signer/x",
            "&return=nostrvault://signer?x=1",
            "&return=nostrvault://signer%3Fx%3D1",
            "&return=nostrvault://signer%23f",
            "&return=nostrvault://user@signer",
            "&return=nostrvault://signer:80",
            "&return=NostrVault://signer",
            "&return=nostrvault://SIGNER",
            "&return=https://signer",
            "&return=https://evil.example/nostrvault://signer",
            "&return=evilvault://signer",
            "&return=%20nostrvault://signer",
            "&return=",
        ]
        for tail in bad {
            let u = url("meshign://connect?client=\(client)\(tail)")
            XCTAssertEqual(DeeplinkRouter.route(url: u, accountCount: 1, fipsOnly: true), .ignore, tail)
            XCTAssertNil(ConnectHandoff(u), tail)
        }
    }

    func testRefusesOtherMeshignForms() {
        for raw in [
            "meshign://pair?client=\(client)&return=nostrvault://signer",
            "meshign://connect/x?client=\(client)&return=nostrvault://signer",
        ] {
            XCTAssertEqual(DeeplinkRouter.route(url: url(raw), accountCount: 1, fipsOnly: true), .ignore, raw)
        }
        // The router passes it, but a bad client key or a relay leaves no ask.
        XCTAssertNil(ConnectHandoff(handoffURL(client: "zz")))
        XCTAssertNil(ConnectHandoff(url("meshign://connect?client=\(client)&relay=wss://r.example&return=nostrvault://signer")))
    }

    func testOtherSchemesStillRefusedWhenFipsOnly() {
        XCTAssertEqual(DeeplinkRouter.route(url: url("nostrconnect://\(client)?relay=wss%3A%2F%2Fr.example&secret=s"),
                                            accountCount: 1, fipsOnly: true), .ignore)
    }

    // MARK: - Allow → return

    func testAllowReturnsLinkWithSecretBoundToThisClient() throws {
        let h = try XCTUnwrap(ConnectHandoff(handoffURL()))
        XCTAssertEqual(h.link.client, client)
        XCTAssertEqual(h.link.name, "Nostr Vault")
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer), "nothing before Allow")

        guard case .open(let ret) = h.complete(signer: signer, nodeNpub: node) else { return XCTFail() }
        let b = try bunker(in: ret)
        XCTAssertEqual(b.scheme, "bunker")
        XCTAssertEqual(b.host, signer)
        XCTAssertNil(b.queryItems?.first { $0.name == "relay" }, "no relay in the link")
        XCTAssertEqual(b.queryItems?.first { $0.name == "fips" }?.value, node)
        XCTAssertEqual(b.queryItems?.first { $0.name == "fips_port" }?.value, "4846")
        let secret = try XCTUnwrap(b.queryItems?.first { $0.name == "secret" }?.value)

        // #3: the secret is the pre-bound one, and only this client can use it.
        let bind = try XCTUnwrap(SharedStorage.pendingPreBind(for: signer))
        XCTAssertEqual(bind.client, client)
        XCTAssertEqual(bind.secret, secret)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: client), "no grant before connect")
        let meta = LightSigner.ConnectMetadata(name: "Thief", url: nil, imageURL: nil)
        XCTAssertEqual(LightSigner.connectGate(providedSecret: secret, signer: signer, client: other, metadata: meta),
                       .rejected(.boundToOtherClient), "a stolen return is useless to another key")
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: other))
        XCTAssertEqual(LightSigner.connectGate(providedSecret: secret, signer: signer, client: client,
                                               metadata: .init(name: "Nostr Vault", url: nil, imageURL: nil)),
                       .paired(isNew: true))
    }

    func testReturnedLinkExpiresAfterTenMinutes() throws {
        let h = try XCTUnwrap(ConnectHandoff(handoffURL()))
        let t0 = Date()
        guard case .open(let ret) = h.complete(signer: signer, nodeNpub: node, now: t0) else { return XCTFail() }
        let secret = try XCTUnwrap(try bunker(in: ret).queryItems?.first { $0.name == "secret" }?.value)
        let late = t0.addingTimeInterval(SharedStorage.bunkerSecretTTL + 1)
        XCTAssertEqual(SharedStorage.bunkerSecretTTL, 600)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer, now: late))
        XCTAssertEqual(LightSigner.connectGate(providedSecret: secret, signer: signer, client: client,
                                               metadata: .init(name: nil, url: nil, imageURL: nil), now: late),
                       .rejected(.expired))
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: client))
    }

    func testAlreadyPairedReturnsNoSecret() throws {
        let s = SharedStorage.getBunkerSecret(for: signer)
        XCTAssertEqual(LightSigner.connectGate(providedSecret: s, signer: signer, client: client,
                                               metadata: .init(name: "NV", url: nil, imageURL: nil)),
                       .paired(isNew: true))
        let h = try XCTUnwrap(ConnectHandoff(handoffURL()))
        guard case .open(let ret) = h.complete(signer: signer, nodeNpub: node) else { return XCTFail() }
        let b = try bunker(in: ret)
        XCTAssertNil(b.queryItems?.first { $0.name == "secret" }, "no secret handed out for a paired app")
        XCTAssertEqual(b.queryItems?.first { $0.name == "fips" }?.value, node)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))
    }

    func testCapReachedOpensNothing() throws {
        for i in 0..<Account.maxClientsPerAccount {
            SharedStorage.setClientRelayUrls(pubkey: "other\(i)", relayUrls: [], signer: signer)
        }
        let h = try XCTUnwrap(ConnectHandoff(handoffURL()))
        XCTAssertEqual(h.complete(signer: signer, nodeNpub: node), .capReached)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))
    }

    func testNodeOffBindsNothing() throws {
        let h = try XCTUnwrap(ConnectHandoff(handoffURL()))
        XCTAssertEqual(h.complete(signer: signer, nodeNpub: ""), .nodeOff)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))
    }

    func testReturnURLKeepsBunkerLinkInOneValue() throws {
        let raw = "bunker://\(signer)?fips=\(node)&fips_port=4846&secret=a+b/c"
        let ret = ConnectHandoff.returnURL(url("nostrvault://signer"), bunker: raw)
        XCTAssertTrue(ret.absoluteString.hasPrefix("nostrvault://signer?link=bunker%3A%2F%2F"))
        XCTAssertFalse(ret.query!.dropFirst("link=".count).contains("&"))
        let outer = try XCTUnwrap(URLComponents(url: ret, resolvingAgainstBaseURL: false))
        XCTAssertEqual(outer.queryItems?.first?.value, raw, "round-trips exactly")
    }
}
