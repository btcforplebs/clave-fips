import XCTest
@testable import Clave

/// Audit round 2 (RESEARCH/MESHIGN_AUDIT_ROUND2_2026_12_18.md), signer items:
/// M1 + S1 a pairing made with the secret starts at `.low`, S2 the protected
/// kinds cover the DM / mute / AUTH lists, N1 the dedupe window covers the
/// door's skew, N3 the outbox drain loses nothing, and the stale-lock break
/// spares a fresh lock and the connect gate doesn't fail open.
@MainActor
final class MeshignAudit2SignerTests: XCTestCase {

    private var signerPriv = Data()
    private var signer = ""
    private let node = "npub1fipsnodeexample"
    private let dedupeKey = "test.audit2.processedEventIDs"

    override func setUp() {
        super.setUp()
        signerPriv = Self.randomKey()
        signer = try! LightEvent.pubkeyHex(from: signerPriv)
        SharedStorage._setProcessedEventIDsKeyForTesting(dedupeKey)
        wipe()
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

    private func unsignedNote(_ kind: Int, pubkey: String) -> String {
        let ev: [String: Any] = ["kind": kind, "content": "hi", "tags": [[String]](),
                                 "created_at": Int(Date().timeIntervalSince1970), "pubkey": pubkey]
        return String(data: try! JSONSerialization.data(withJSONObject: ev), encoding: .utf8)!
    }

    // MARK: - M1 + S1: a secret pairing asks for everything

    func testSecretConnectPairsAtLowWithNoMethodGrants() {
        let client = String(repeating: "a1", count: 32)
        let gate = LightSigner.connectGate(providedSecret: SharedStorage.getBunkerSecret(for: signer),
                                           signer: signer, client: client, metadata: .empty)
        XCTAssertEqual(gate, .paired(isNew: true))
        let perms = try! XCTUnwrap(SharedStorage.getClientPermissions(signer: signer, client: client))
        XCTAssertEqual(perms.trustLevel, .low, "whoever holds the secret pairs with no tap: ask every time")
        XCTAssertTrue(perms.methodPermissions.isEmpty, "no DM encrypt/decrypt without asking")
        XCTAssertFalse(perms.isKindAllowed(1, protectedKinds: SharedStorage.getProtectedKinds()))
    }

    /// The meshign://connect handoff end to end: the app that opened it with
    /// its own key and got the return link pairs, then every sign and every
    /// DM decrypt waits for a tap and nothing is answered.
    func testHandoffPairingQueuesSignAndDecrypt() async throws {
        let clientPriv = Self.randomKey()
        let client = try LightEvent.pubkeyHex(from: clientPriv)
        let h = try XCTUnwrap(ConnectHandoff(URL(string:
            "meshign://connect?client=\(client)&name=Nostr%20Vault&return=nostrvault://signer")!))
        guard case .open(let ret) = h.complete(signer: signer, nodeNpub: node) else { return XCTFail("no return") }
        let link = try XCTUnwrap(URLComponents(url: ret, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "link" }?.value)
        let secret = try XCTUnwrap(URLComponents(string: link)?.queryItems?.first { $0.name == "secret" }?.value)

        let (c, sentC) = try await run(request(from: clientPriv, method: "connect", params: [signer, secret]))
        XCTAssertEqual(c.status, "signed")
        XCTAssertEqual(sentC, 1)
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: client)?.trustLevel, .low)

        let (s, sentS) = try await run(request(from: clientPriv, method: "sign_event",
                                               params: [unsignedNote(1, pubkey: signer)]))
        XCTAssertEqual(s.status, "pending", "a kind-1 note waits for a tap")
        XCTAssertEqual(sentS, 0)

        let peer = try LightEvent.pubkeyHex(from: Self.randomKey())
        let (d, sentD) = try await run(request(from: clientPriv, method: "nip44_decrypt", params: [peer, "AAAA"]))
        XCTAssertEqual(d.status, "pending", "DM decrypt waits for a tap")
        XCTAssertEqual(sentD, 0)
        XCTAssertEqual(SharedStorage.getPendingRequests(for: signer).count, 2)

        // Still answered without a tap: who am I (it already has the npub).
        let (p, sentP) = try await run(request(from: clientPriv, method: "get_public_key", params: []))
        XCTAssertEqual(p.status, "signed")
        XCTAssertEqual(sentP, 1)
    }

    /// Raising the app is the user's call and a later re-pair keeps it.
    func testRepairKeepsTrustTheUserRaised() {
        let client = String(repeating: "a1", count: 32)
        _ = LightSigner.connectGate(providedSecret: SharedStorage.getBunkerSecret(for: signer),
                                    signer: signer, client: client, metadata: .empty)
        var perms = SharedStorage.getClientPermissions(signer: signer, client: client)!
        perms.trustLevel = .medium
        SharedStorage.saveClientPermissions(perms)
        XCTAssertEqual(LightSigner.connectGate(providedSecret: SharedStorage.getBunkerSecret(for: signer),
                                               signer: signer, client: client, metadata: .empty),
                       .paired(isNew: false))
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: client)?.trustLevel, .medium)
    }

    // MARK: - S2: protected kinds

    private let s2Kinds: Set<Int> = [10050, 10000, 22242, 10019, 10006, 10007]

    func testDefaultProtectsDMAndAuthLists() {
        let kinds = SharedStorage.getProtectedKinds()
        XCTAssertTrue(kinds.isSuperset(of: [0, 3, 5, 10002, 30078]), "old defaults kept")
        XCTAssertTrue(kinds.isSuperset(of: s2Kinds), "missing: \(s2Kinds.subtracting(kinds).sorted())")
        let medium = ClientPermissions(pubkey: "c", trustLevel: .medium, kindOverrides: [:], methodPermissions: [],
                                       connectedAt: 0, lastSeen: 0, requestCount: 0)
        for k in s2Kinds { XCTAssertFalse(medium.isKindAllowed(k, protectedKinds: kinds), "kind \(k) must ask") }
        XCTAssertTrue(medium.isKindAllowed(1, protectedKinds: kinds), "a note still signs at medium")
    }

    /// An install that saved its own list before gets the new kinds once,
    /// keeps its own changes, and a kind removed afterwards stays removed.
    func testExistingInstallMigratesOnceAndKeepsUserChoices() {
        SharedConstants.sharedDefaults.set([0, 3, 7], forKey: SharedConstants.blockedKindsKey) // old build, user added 7, removed 5
        let migrated = SharedStorage.getProtectedKinds()
        XCTAssertEqual(migrated, Set([0, 3, 7]).union(s2Kinds))
        XCTAssertFalse(migrated.contains(5), "a kind the user removed before stays removed")

        var mine = migrated
        mine.remove(22242)
        SharedStorage.setProtectedKinds(mine)
        XCTAssertFalse(SharedStorage.getProtectedKinds().contains(22242), "migration runs once")
        XCTAssertEqual(SharedStorage.getProtectedKinds(), mine)
    }

    /// Tron's nit: the migration runs under the storage lock and re-reads
    /// inside it. While another process holds the lock it writes the user's
    /// own list (already v2); the migration must keep that, not the stale read.
    func testMigrationUnderLockKeepsAnEditMadeMeanwhile() {
        SharedConstants.sharedDefaults.set([0, 3], forKey: SharedConstants.blockedKindsKey) // pre-v2 install
        SharedStorage._plantLockForTesting(ageSeconds: 0, fill: 4) // another process holds the lock
        let done = expectation(description: "migrate")
        let box = Box()
        DispatchQueue.global().async {
            let kinds = SharedStorage.getProtectedKinds()
            box.events = [["kinds": kinds.sorted()]]
            done.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.3)
        // The holder writes the user's edit, as setProtectedKinds would, then lets go.
        SharedConstants.sharedDefaults.set([1, 7], forKey: SharedConstants.blockedKindsKey)
        SharedConstants.sharedDefaults.set(2, forKey: "protectedKindsVersion")
        SharedStorage._removeLockForTesting()
        wait(for: [done], timeout: 10)
        XCTAssertEqual(box.events.first?["kinds"] as? [Int], [1, 7], "migration overwrote an edit made under the lock")
        XCTAssertEqual(Set(SharedConstants.sharedDefaults.array(forKey: SharedConstants.blockedKindsKey) as? [Int] ?? []), [1, 7])
    }

    // MARK: - N1: dedupe outlives the door's skew

    func testDedupeKeepsIdsForTwiceTheDoorSkew() {
        XCTAssertGreaterThanOrEqual(SharedStorage.processedEventIDsAgeWindow, 2 * SharedStorage.requestMaxSkew)
        XCTAssertGreaterThanOrEqual(SharedStorage.processedEventIDsCap, 1024)
        let at = Date().timeIntervalSince1970 - SharedStorage.requestMaxSkew + 5 // the door still takes it
        XCTAssertEqual(SharedStorage.markEventProcessed(eventId: "r", createdAt: at), .markedNew)
        XCTAssertEqual(SharedStorage.markEventProcessed(eventId: "r", createdAt: at), .alreadyProcessed,
                       "a replay the door would still take is caught")
    }

    // MARK: - N3: the outbox loses no reply

    func testOutboxDrainRacingPostsLosesNothing() {
        let total = 48
        let drained = Box()
        let lock = NSLock()
        let group = DispatchGroup()
        for i in 0..<total {
            DispatchQueue.global().async(group: group) {
                FipsOutbox.post(["id": "\(i)", "kind": 24133])
                let got = FipsOutbox.drain()
                lock.lock(); drained.events += got; lock.unlock()
            }
        }
        group.wait()
        drained.events += FipsOutbox.drain()
        let ids = Set(drained.events.compactMap { $0["id"] as? String })
        XCTAssertEqual(ids.count, total, "every posted reply is drained once")
        XCTAssertEqual(drained.events.count, total, "and none twice")
    }

    // MARK: - Stale-lock break race + no fail-open

    /// Process B read the stale lock S; meanwhile process A broke it and took
    /// a fresh lock F. B's break must not delete F.
    func testStaleBreakSparesAFreshLockTakenMeanwhile() {
        let stale = SharedStorage._plantLockForTesting(ageSeconds: SharedStorage.lockStaleAfter + 5, fill: 7)
        let fresh = SharedStorage._plantLockForTesting(ageSeconds: 0, fill: 9) // A broke S and took F
        SharedStorage._breakStaleLockForTesting(stale)                         // B, late
        XCTAssertEqual(SharedStorage._lockItemValueForTesting, fresh, "B deleted A's fresh lock")
    }

    func testLegacyStaleLockIsStillBroken() {
        SharedStorage._plantLockForTesting(ageSeconds: SharedStorage.lockStaleAfter + 5, legacy: true)
        let start = Date()
        var held = false
        SharedStorage.locked { held = SharedStorage._holdsCrossProcessLockForTesting }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        XCTAssertTrue(held, "the lock was taken, not skipped")
        XCTAssertFalse(SharedStorage._lockItemExistsForTesting)
    }

    /// Another process keeps the lock fresh past the wait: the connect gate
    /// refuses instead of pairing under the in-process lock only.
    func testConnectGateFailsClosedWhenLockCantBeHad() {
        let client = String(repeating: "a1", count: 32)
        let secret = SharedStorage.getBunkerSecret(for: signer)
        let stop = Box()
        SharedStorage._plantLockForTesting(ageSeconds: 0, fill: 5)
        let holder = Thread {
            while stop.events.isEmpty {
                SharedStorage._refreshLockForTesting(fill: 5)
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        holder.start()
        defer { stop.events.append([:]); Thread.sleep(forTimeInterval: 0.3); SharedStorage._removeLockForTesting() }
        Thread.sleep(forTimeInterval: 0.1)
        let gate = LightSigner.connectGate(providedSecret: secret, signer: signer, client: client, metadata: .empty)
        XCTAssertEqual(gate, .busy)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: signer, client: client), "nothing written")
    }
}
