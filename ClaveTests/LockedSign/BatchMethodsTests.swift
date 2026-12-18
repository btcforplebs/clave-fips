import XCTest
@testable import Clave

/// Locked signing M3: `sign_events`, `nip04_decrypt_many`, `nip44_decrypt_many`.
/// All or nothing: a batch runs only when every item is already allowed, and
/// is never queued for a tap.
@MainActor
final class BatchMethodsTests: XCTestCase {
    private var signerPriv = Data()
    private var signer = ""
    private var clientPriv = Data()
    private var client = ""
    private let dedupeKey = "test.batch.processedEventIDs"

    override func setUp() {
        super.setUp()
        signerPriv = Self.randomKey()
        signer = try! LightEvent.pubkeyHex(from: signerPriv)
        clientPriv = Self.randomKey()
        client = try! LightEvent.pubkeyHex(from: clientPriv)
        SharedStorage._setProcessedEventIDsKeyForTesting(dedupeKey)
        wipe()
        let gate = LightSigner.connectGate(providedSecret: SharedStorage.getBunkerSecret(for: signer),
                                           signer: signer, client: client, metadata: .empty)
        XCTAssertEqual(gate, .paired(isNew: true))
    }

    override func tearDown() {
        FipsResponseRoute.setDeliver(nil)
        wipe()
        SharedStorage._resetProcessedEventIDsKeyForTesting()
        super.tearDown()
    }

    private func wipe() {
        SharedStorage._removeLockForTesting()
        for k in [SharedConstants.connectedClientsKey, SharedConstants.clientPermissionsKey,
                  SharedConstants.bunkerSecretsKey, SharedConstants.activityLogKey,
                  SharedConstants.pendingRequestsKey, SharedConstants.blockedKindsKey,
                  "protectedKindsVersion", "bunkerSecretsIssuedAt", "fipsPreBinds",
                  FipsOutbox.key, dedupeKey] {
            SharedConstants.sharedDefaults.removeObject(forKey: k)
        }
    }

    private static func randomKey() -> Data {
        var b = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &b)
        return Data(b)
    }

    private func trust(_ level: TrustLevel, methods: Set<String> = []) {
        var p = SharedStorage.getClientPermissions(signer: signer, client: client)!
        p.trustLevel = level
        p.methodPermissions = methods
        SharedStorage.saveClientPermissions(p)
    }

    private final class Box: @unchecked Sendable { var events: [[String: Any]] = [] }

    /// Runs one request; returns its status and the decoded reply, if any.
    private func run(_ method: String, _ params: [String]) async throws -> (String, [String: Any]?) {
        let body = try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "method": method, "params": params])
        let ct = try LightCrypto.encrypt(privateKey: clientPriv, publicKey: Data(hexString: signer)!,
                                         plaintext: String(decoding: body, as: UTF8.self))
        let ev = try LightEvent.sign(privateKey: clientPriv, kind: 24133, content: ct, tags: [["p", signer]]).toDict()
        let box = Box()
        FipsResponseRoute.setDeliver { e in box.events.append(e); return true }
        let r = try await LightSigner.handleRequest(privateKey: signerPriv, requestEvent: ev, skipDedupe: true,
                                                    responseRelayUrl: FipsResponseRoute.doorURL)
        guard let reply = box.events.first, let c = reply["content"] as? String else { return (r.status, nil) }
        let plain = try LightCrypto.decrypt(privateKey: clientPriv, publicKey: Data(hexString: signer)!, payload: c)
        return (r.status, try JSONSerialization.jsonObject(with: Data(plain.utf8)) as? [String: Any])
    }

    private func note(_ kind: Int) -> String {
        let ev: [String: Any] = ["kind": kind, "content": "hi", "tags": [[String]](),
                                 "created_at": Int(Date().timeIntervalSince1970), "pubkey": signer]
        return String(decoding: try! JSONSerialization.data(withJSONObject: ev), as: UTF8.self)
    }

    private func items(_ reply: [String: Any]?) -> [[String: String]] {
        guard let s = reply?["result"] as? String else { return [] }
        return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [[String: String]] ?? []
    }

    // MARK: sign_events

    func testAFullyAllowedBatchSignsEveryItemInOrder() async throws {
        trust(.medium)
        let (status, reply) = try await run("sign_events", [note(1), note(7), note(1)])
        XCTAssertEqual(status, "signed")
        let out = items(reply)
        XCTAssertEqual(out.count, 3)
        let kinds = out.compactMap { $0["result"].flatMap { ClientPermissions.batchKind($0) } }
        XCTAssertEqual(kinds, [1, 7, 1])
        for o in out {
            let ev = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(o["result"]!.utf8))) as? [String: Any])
            XCTAssertTrue(LightEvent.verify(event: ev))
            XCTAssertEqual(ev["pubkey"] as? String, signer)
        }
    }

    func testOneProtectedKindRefusesTheWholeBatchAndQueuesNothing() async throws {
        trust(.medium)
        // Kind 3 (follows) is protected at medium: it needs a tap.
        let (status, reply) = try await run("sign_events", [note(1), note(3)])
        XCTAssertEqual(status, "blocked")
        XCTAssertEqual(reply?["error"] as? String, LightSigner.batchNotAllowed)
        XCTAssertEqual(reply?["result"] as? String, "")
        XCTAssertTrue(SharedStorage.getPendingRequests(for: signer).isEmpty, "a batch is never queued")
    }

    func testAtLowTrustNoBatchSigns() async throws {
        trust(.low)
        let (status, reply) = try await run("sign_events", [note(1)])
        XCTAssertEqual(status, "blocked")
        XCTAssertEqual(reply?["error"] as? String, LightSigner.batchNotAllowed)
    }

    func testAnItemWithoutAKindRefusesTheBatch() async throws {
        trust(.full)
        let (status, _) = try await run("sign_events", [note(1), #"{"content":"no kind"}"#])
        XCTAssertEqual(status, "blocked")
    }

    func testBatchCaps() async throws {
        trust(.full)
        let (s1, _) = try await run("sign_events", Array(repeating: note(1), count: ClientPermissions.maxBatchItems + 1))
        XCTAssertEqual(s1, "blocked", "over 50 items")
        // Over 64 KB can't travel in one NIP-44 request (64 KB plaintext cap),
        // so the byte cap is checked below the transport.
        let big = String(repeating: "x", count: 33_000)
        XCTAssertFalse(ClientPermissions.batchFits([big, big]), "over 64 KB")
        XCTAssertNil(LightSigner.processBatch(method: "sign_events", params: [big, big], privateKey: Self.randomKey()).0)
        let (s3, _) = try await run("sign_events", [])
        XCTAssertEqual(s3, "blocked", "empty")
        XCTAssertTrue(ClientPermissions.batchFits(Array(repeating: "x", count: ClientPermissions.maxBatchItems)))
    }

    func testABatchWhoseReplyWouldNotFitNIP44SaysSplit() async throws {
        trust(.full)
        // Input fits (under 64 KB), but the signed events, escaped twice in
        // the reply, would pass NIP-44's 65,535-byte limit.
        let fat = note(1).replacingOccurrences(of: "\"hi\"", with: "\"" + String(repeating: "x", count: 2_700) + "\"")
        let batch = Array(repeating: fat, count: 22)
        XCTAssertTrue(ClientPermissions.batchFits(batch))
        let (_, reply) = try await run("sign_events", batch)
        XCTAssertEqual(reply?["error"] as? String, LightSigner.batchTooLarge, "the client must get an answer")
        // Half of it fits and signs.
        let (status, half) = try await run("sign_events", Array(batch.prefix(11)))
        XCTAssertEqual(status, "signed")
        XCTAssertEqual(items(half).count, 11)
    }

    // MARK: decrypt_many

    func testDecryptManyNeedsTheSingleMethodGrant() async throws {
        let peerPriv = Self.randomKey()
        let peer = try LightEvent.pubkeyHex(from: peerPriv)
        let ct = try LightCrypto.nip44Encrypt(privateKey: peerPriv, publicKey: Data(hexString: signer)!, plaintext: "secret")
        let item = String(decoding: try JSONSerialization.data(withJSONObject: [peer, ct]), as: UTF8.self)

        trust(.full) // full trust covers kinds, not DM decrypts
        let (s0, _) = try await run("nip44_decrypt_many", [item])
        XCTAssertEqual(s0, "blocked")

        trust(.full, methods: ["nip04_decrypt"])
        let (s1, _) = try await run("nip44_decrypt_many", [item])
        XCTAssertEqual(s1, "blocked", "a nip04 grant does not cover nip44")

        trust(.full, methods: ["nip44_decrypt"])
        let (s2, reply) = try await run("nip44_decrypt_many", [item, item])
        XCTAssertEqual(s2, "signed")
        XCTAssertEqual(items(reply), [["result": "secret"], ["result": "secret"]])
    }

    func testABadCiphertextFailsOnlyItsItem() async throws {
        trust(.full, methods: ["nip44_decrypt"])
        let peerPriv = Self.randomKey()
        let peer = try LightEvent.pubkeyHex(from: peerPriv)
        let ct = try LightCrypto.nip44Encrypt(privateKey: peerPriv, publicKey: Data(hexString: signer)!, plaintext: "ok")
        let good = String(decoding: try JSONSerialization.data(withJSONObject: [peer, ct]), as: UTF8.self)
        let bad = String(decoding: try JSONSerialization.data(withJSONObject: [peer, "AAAA"]), as: UTF8.self)
        let (_, reply) = try await run("nip44_decrypt_many", [good, bad])
        let out = items(reply)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0], ["result": "ok"])
        XCTAssertNotNil(out[1]["error"])
    }

    func testAMalformedDecryptItemRefusesTheBatch() async throws {
        trust(.full, methods: ["nip04_decrypt"])
        let (status, _) = try await run("nip04_decrypt_many", [#"["only-one"]"#])
        XCTAssertEqual(status, "blocked")
    }

    func testDescribeListsTheBatchMethods() {
        let (r, _) = LightSigner.processRequest(method: "describe", params: [], privateKey: Self.randomKey())
        for m in ["sign_events", "nip04_decrypt_many", "nip44_decrypt_many"] { XCTAssertTrue(r!.contains("\"\(m)\"")) }
    }

    // MARK: setting

    func testSignWhileLockedIsOffByDefault() {
        XCTAssertNil(UserDefaults.standard.object(forKey: LockedSign.enabledKey), "never set on a fresh install")
        XCTAssertFalse(LockedSign.shared.isEnabled)
        XCTAssertEqual(LockedSign.shared.state, .off)
        XCTAssertEqual(LockedSign.State.off.caption, "Off.")
    }
}
