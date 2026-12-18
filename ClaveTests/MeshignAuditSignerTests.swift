import XCTest
@testable import Clave

/// Pre-public audit (RESEARCH/MESHIGN_PREPUBLIC_AUDIT_2026_12_17.md), signer
/// items: #2 secret race + expiry, #3 pre-bind is pending only + plain names,
/// #4 touchClient under the cross-process lock, #5 no logging of unpaired
/// traffic, #7 no signed reply to unpaired clients, #10 NIP-04 IV length,
/// and Export with no passcode.
final class MeshignAuditSignerTests: XCTestCase {

    private var signerPriv = Data()
    private var signer = ""
    private let clientA = String(repeating: "a1", count: 32)
    private let clientB = String(repeating: "b2", count: 32)

    override func setUp() {
        super.setUp()
        signerPriv = Self.randomKey()
        signer = try! LightEvent.pubkeyHex(from: signerPriv)
        wipe()
    }

    override func tearDown() {
        FipsResponseRoute.setDeliver(nil)
        wipe()
        super.tearDown()
    }

    private func wipe() {
        SharedStorage._removeLockForTesting()
        for k in [SharedConstants.connectedClientsKey, SharedConstants.clientPermissionsKey,
                  SharedConstants.bunkerSecretsKey, SharedConstants.activityLogKey,
                  "bunkerSecretsIssuedAt", "fipsPreBinds"] {
            SharedConstants.sharedDefaults.removeObject(forKey: k)
        }
    }

    private static func randomKey() -> Data {
        var b = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &b)
        return Data(b)
    }

    private func gate(_ secret: String, _ client: String, now: Date = Date()) -> LightSigner.ConnectGate {
        LightSigner.connectGate(providedSecret: secret, signer: signer, client: client,
                                metadata: .empty, now: now)
    }

    // MARK: - #2 one secret pairs one client, and it expires

    func testConcurrentConnectsOnOneSecretPairExactlyOne() {
        let secret = SharedStorage.getBunkerSecret(for: signer)
        let clients = (0..<8).map { String(format: "%064x", $0 + 1) }
        let results = UnsafeMutableBufferPointer<LightSigner.ConnectGate>.allocate(capacity: clients.count)
        defer { results.deallocate() }
        DispatchQueue.concurrentPerform(iterations: clients.count) { i in
            results[i] = gate(secret, clients[i])
        }
        let paired = results.filter { $0 == .paired(isNew: true) }.count
        XCTAssertEqual(paired, 1, "one secret must pair exactly one client: \(Array(results))")
        XCTAssertEqual(SharedStorage.getConnectedClients(for: signer).count, 1)
        XCTAssertEqual(SharedStorage.getClientPermissions(forSigner: signer).count, 1)
        XCTAssertNotEqual(SharedStorage.getBunkerSecret(for: signer), secret, "used secret is rotated")
    }

    func testSecretExpires() {
        let t0 = Date()
        let secret = SharedStorage.getBunkerSecret(for: signer, now: t0)
        let late = t0.addingTimeInterval(SharedStorage.bunkerSecretTTL + 1)
        XCTAssertEqual(gate(secret, clientA, now: late), .rejected(.expired))
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: clientA))
        // Positive control: the same secret inside the window pairs.
        XCTAssertEqual(gate(secret, clientA, now: t0.addingTimeInterval(5)), .paired(isNew: true))
        // Reading after expiry gives a new secret, not the stale one.
        let s2 = SharedStorage.getBunkerSecret(for: signer, now: late.addingTimeInterval(SharedStorage.bunkerSecretTTL))
        XCTAssertNotEqual(s2, secret)
    }

    func testUntimedLegacySecretIsNotInherited() {
        SharedConstants.sharedDefaults.removeObject(forKey: SharedConstants.bunkerSecretsKey)
        SharedConstants.sharedDefaults.set("legacyhex", forKey: SharedConstants.bunkerSecretKey)
        defer { SharedConstants.sharedDefaults.removeObject(forKey: SharedConstants.bunkerSecretKey) }
        XCTAssertNotEqual(SharedStorage.getBunkerSecret(for: signer), "legacyhex")
        XCTAssertEqual(gate("legacyhex", clientA), .rejected(.invalid))
    }

    func testWrongSecretRejectedAndPairedClientReconnects() {
        _ = SharedStorage.getBunkerSecret(for: signer)
        XCTAssertEqual(gate("nope", clientA), .rejected(.invalid))
        XCTAssertEqual(gate("", clientA), .rejected(.invalid))
        XCTAssertEqual(gate(SharedStorage.getBunkerSecret(for: signer), clientA), .paired(isNew: true))
        XCTAssertEqual(gate("", clientA), .reconnected)
    }

    func testCapReachedDoesNotUseUpSecret() {
        for i in 0..<Account.maxClientsPerAccount {
            SharedStorage.setClientRelayUrls(pubkey: "other\(i)", relayUrls: [], signer: signer)
        }
        let secret = SharedStorage.getBunkerSecret(for: signer)
        XCTAssertEqual(gate(secret, clientA), .capReached)
        XCTAssertEqual(SharedStorage.getBunkerSecret(for: signer), secret)
    }

    // MARK: - Cross-process lock (#2, #4)

    func testStaleLockIsBroken() {
        SharedStorage._plantLockForTesting(ageSeconds: SharedStorage.lockStaleAfter + 5)
        let start = Date()
        SharedStorage.locked { }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "a dead holder's lock is broken at once")
        XCTAssertFalse(SharedStorage._lockItemExistsForTesting, "lock item removed after use")
    }

    /// Another process holds the lock: touchClient waits for it instead of
    /// writing the list under that process (audit #4).
    func testTouchClientWaitsForAnotherProcessesLock() {
        _ = gate(SharedStorage.getBunkerSecret(for: signer), clientA)
        let before = SharedStorage.getClientPermissions(signer: signer, client: clientA)!.requestCount
        SharedStorage._plantLockForTesting(ageSeconds: 0)
        let done = expectation(description: "touch")
        let signer = self.signer, clientA = self.clientA
        DispatchQueue.global().async {
            SharedStorage.touchClient(pubkey: clientA, signer: signer)
            done.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: clientA)?.requestCount, before,
                       "touchClient must not write while another process holds the lock")
        // The other process unpairs, then lets go.
        var all = SharedStorage.getClientPermissions()
        all.removeAll { $0.pubkey == clientA }
        SharedConstants.sharedDefaults.set(try! JSONEncoder().encode(all), forKey: SharedConstants.clientPermissionsKey)
        SharedStorage._removeLockForTesting()
        wait(for: [done], timeout: 10)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: clientA),
                     "unpair must stay done: touchClient re-reads inside the lock")
    }

    // MARK: - #3 pre-bind is pending {client, secret, expiry}

    func testPreBindGrantsNothingAndBindsSecretToItsClient() {
        let link = PreBindLink("meshign://connect?client=\(clientA)&name=NV")!
        XCTAssertEqual(link.allow(signer: signer), .allowed)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: clientA), "no permission before connect")
        XCTAssertEqual(SharedStorage.getConnectedClients(for: signer).count, 0)
        let bind = SharedStorage.pendingPreBind(for: signer)
        XCTAssertEqual(bind?.client, clientA)
        let secret = SharedStorage.getBunkerSecret(for: signer)
        XCTAssertEqual(bind?.secret, secret)

        XCTAssertEqual(gate(secret, clientB), .rejected(.boundToOtherClient), "someone else's secret")
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: clientB))
        XCTAssertEqual(gate(secret, clientA), .paired(isNew: true))
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer), "used up")
        XCTAssertEqual(link.allow(signer: signer), .alreadyAllowed)
    }

    func testPreBindExpires() {
        let t0 = Date()
        XCTAssertEqual(SharedStorage.preBind(client: clientA, signer: signer, now: t0), .bound)
        let secret = SharedStorage.pendingPreBind(for: signer, now: t0)!.secret
        let late = t0.addingTimeInterval(SharedStorage.bunkerSecretTTL + 1)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer, now: late))
        XCTAssertEqual(gate(secret, clientA, now: late), .rejected(.expired))
    }

    func testPreBindReplacedByNewSecret() {
        XCTAssertEqual(SharedStorage.preBind(client: clientA, signer: signer), .bound)
        let fresh = SharedStorage.rotateBunkerSecret(for: signer)
        XCTAssertNil(SharedStorage.pendingPreBind(for: signer))
        XCTAssertEqual(gate(fresh, clientB), .paired(isNew: true), "a new QR is not bound to the old client")
    }

    func testNamesArePlainCharactersOnly() {
        XCTAssertEqual(LightSigner.cleanClientName("Nostr Vault"), "Nostr Vault")
        XCTAssertEqual(LightSigner.cleanClientName("Nostr Vault\" ✓"), "Nostr Vault")
        XCTAssertEqual(LightSigner.cleanClientName("“Damus” ✔︎ ☑ 🔒"), "Damus")
        XCTAssertEqual(LightSigner.cleanClientName("a\u{0301}\u{0301}\u{0301}b"), "ab")
        XCTAssertEqual(LightSigner.cleanClientName("Évian 2 (beta)"), "Évian 2 (beta)")
        XCTAssertNil(LightSigner.cleanClientName("\"✓\""))
        let link = PreBindLink("meshign://connect?client=\(clientA)&name=%22Meshign%22%20%E2%9C%93")!
        XCTAssertEqual(link.name, "Meshign")
        XCTAssertEqual(link.label, "An app that calls itself \"Meshign\"")
        // A connect's metadata name is cleaned the same way.
        let s = SharedStorage.getBunkerSecret(for: signer)
        _ = LightSigner.connectGate(providedSecret: s, signer: signer, client: clientA,
                                    metadata: .init(name: "Bank ✓ \"verified\"", url: nil, imageURL: nil))
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: clientA)?.name, "Bank verified")
    }

    // MARK: - #5 + #7 unpaired: no log, no signed reply

    private func request(from clientPriv: Data, method: String, params: [String]) throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "method": method, "params": params])
        let ct = try LightCrypto.encrypt(privateKey: clientPriv, publicKey: Data(hexString: signer)!,
                                         plaintext: String(data: body, encoding: .utf8)!)
        return try LightEvent.sign(privateKey: clientPriv, kind: 24133, content: ct, tags: [["p", signer]]).toDict()
    }

    private final class Box: @unchecked Sendable { var events: [[String: Any]] = [] }

    private func run(_ ev: [String: Any]) async throws -> (LightSigner.RequestResult, Int) {
        let box = Box()
        FipsResponseRoute.setDeliver { e in box.events.append(e); return true }
        let r = try await LightSigner.handleRequest(privateKey: signerPriv, requestEvent: ev, skipDedupe: true,
                                                    responseRelayUrl: FipsResponseRoute.doorURL)
        return (r, box.events.count)
    }

    func testUnpairedClientGetsNoReplyAndIsNotLogged() async throws {
        let stranger = Self.randomKey()
        let (r1, sent1) = try await run(request(from: stranger, method: "get_public_key", params: []))
        XCTAssertEqual(r1.status, "blocked")
        XCTAssertEqual(sent1, 0, "no reply signed by the account to an unpaired client")
        let (r2, sent2) = try await run(request(from: stranger, method: "connect", params: [signer, "wrong"]))
        XCTAssertEqual(r2.status, "blocked")
        XCTAssertEqual(sent2, 0, "bad-secret connect answered the same way: nothing")
        let junk = try LightEvent.sign(privateKey: stranger, kind: 24133, content: "garbage?iv=AAAA",
                                       tags: [["p", signer]]).toDict()
        _ = try await run(junk)
        XCTAssertEqual(SharedStorage.getActivityLog(for: signer).count, 0, "strangers don't reach the log")
    }

    func testPairedClientIsAnsweredAndLogged() async throws {
        let clientPriv = Self.randomKey()
        let secret = SharedStorage.getBunkerSecret(for: signer)
        let (c, sentC) = try await run(request(from: clientPriv, method: "connect", params: [signer, secret]))
        XCTAssertEqual(c.status, "signed")
        XCTAssertEqual(sentC, 1)
        let (p, sentP) = try await run(request(from: clientPriv, method: "get_public_key", params: []))
        XCTAssertNotEqual(p.status, "blocked")
        XCTAssertEqual(sentP, 1)
        XCTAssertGreaterThanOrEqual(SharedStorage.getActivityLog(for: signer).count, 2)
    }

    // MARK: - #10 NIP-04 IV must be 16 bytes

    func testNip04RejectsShortIV() throws {
        let a = Self.randomKey(), b = Self.randomKey()
        let bPub = Data(hexString: try LightEvent.pubkeyHex(from: b))!
        let aPub = Data(hexString: try LightEvent.pubkeyHex(from: a))!
        let good = try LightCrypto.nip04Encrypt(privateKey: a, publicKey: bPub, plaintext: "hi")
        XCTAssertEqual(try LightCrypto.nip04Decrypt(privateKey: b, publicKey: aPub, payload: good), "hi")
        let parts = good.components(separatedBy: "?iv=")
        let ct = parts[0]
        // The real IV plus one byte: CCCrypt would read only the first 16 and
        // decrypt fine, so only the length check refuses it.
        let longer = (Data(base64Encoded: parts[1])! + Data([0])).base64EncodedString()
        XCTAssertThrowsError(try LightCrypto.nip04Decrypt(privateKey: b, publicKey: aPub, payload: "\(ct)?iv=\(longer)"),
                             "a 17-byte IV must be refused")
        for n in [0, 1, 8, 15, 17, 32] {
            let iv = Data(repeating: 1, count: n).base64EncodedString()
            XCTAssertThrowsError(try LightCrypto.nip04Decrypt(privateKey: b, publicKey: aPub, payload: "\(ct)?iv=\(iv)"), "iv \(n)")
        }
    }

    // MARK: - Export without a passcode

    func testExportRefusesWithoutPasscodeAndNeverReadsKey() {
        var loaded = false
        var out: ExportKeySheet.RevealResult?
        ExportKeySheet.runGate(canAuthenticate: false, evaluate: { _ in XCTFail("no auth to run") },
                               load: { loaded = true; return "nsec1x" }, finish: { out = $0 })
        XCTAssertEqual(out, .refused(ExportKeySheet.noPasscodeMessage))
        XCTAssertFalse(loaded)

        ExportKeySheet.runGate(canAuthenticate: true, evaluate: { $0(false, "Cancelled") },
                               load: { loaded = true; return "nsec1x" }, finish: { out = $0 })
        XCTAssertEqual(out, .refused("Cancelled"))
        XCTAssertFalse(loaded)

        ExportKeySheet.runGate(canAuthenticate: true, evaluate: { $0(true, nil) },
                               load: { "nsec1x" }, finish: { out = $0 })
        XCTAssertEqual(out, .key("nsec1x"))
    }
}
