import XCTest
@testable import Clave

/// Issue 33: re-pairing the same app keeps one row and its trust; a request
/// shows once in the activity log; times never read "in 0 sec".
@MainActor
final class Issue33RepairTests: XCTestCase {

    private var signer = ""
    private let vault = LightSigner.ConnectMetadata(name: "Nostr Vault", url: nil, imageURL: nil)

    override func setUp() {
        super.setUp()
        var b = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &b)
        signer = try! LightEvent.pubkeyHex(from: Data(b))
        wipe()
    }

    override func tearDown() {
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

    private func pair(_ client: String, _ metadata: LightSigner.ConnectMetadata) -> LightSigner.ConnectGate {
        LightSigner.connectGate(providedSecret: SharedStorage.getBunkerSecret(for: signer),
                                signer: signer, client: client, metadata: metadata)
    }

    func testRepairSameClientKeyKeepsTrust() {
        let client = String(repeating: "c1", count: 32)
        XCTAssertEqual(pair(client, vault), .paired(isNew: true))
        var perms = SharedStorage.getClientPermissions(signer: signer, client: client)!
        perms.trustLevel = .full
        SharedStorage.saveClientPermissions(perms)

        XCTAssertEqual(pair(client, vault), .paired(isNew: false))
        XCTAssertEqual(SharedStorage.getClientPermissions(forSigner: signer).count, 1)
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: client)?.trustLevel, .full)
    }

    func testRepairSameAppNewClientKeyReplacesRowAndKeepsTrust() {
        let old = String(repeating: "a1", count: 32)
        let new = String(repeating: "b2", count: 32)
        XCTAssertEqual(pair(old, vault), .paired(isNew: true))
        var perms = SharedStorage.getClientPermissions(signer: signer, client: old)!
        perms.trustLevel = .full
        perms.kindOverrides = [7: true]
        perms.methodPermissions = ClientPermissions.defaultMethodPermissions
        SharedStorage.saveClientPermissions(perms)

        XCTAssertEqual(pair(new, vault), .paired(isNew: true))

        let rows = SharedStorage.getClientPermissions(forSigner: signer)
        XCTAssertEqual(rows.map(\.pubkey), [new], "one Nostr Vault row, under the new key")
        XCTAssertEqual(rows.first?.trustLevel, .full)
        XCTAssertEqual(rows.first?.kindOverrides, [7: true])
        XCTAssertEqual(rows.first?.methodPermissions, ClientPermissions.defaultMethodPermissions)
        XCTAssertEqual(SharedStorage.getConnectedClients(for: signer).map(\.pubkey), [new])
    }

    func testDifferentOrNamelessAppStillGetsItsOwnRowAtLow() {
        let vaultKey = String(repeating: "a1", count: 32)
        XCTAssertEqual(pair(vaultKey, vault), .paired(isNew: true))
        var perms = SharedStorage.getClientPermissions(signer: signer, client: vaultKey)!
        perms.trustLevel = .full
        SharedStorage.saveClientPermissions(perms)

        let other = String(repeating: "d4", count: 32)
        XCTAssertEqual(pair(other, .init(name: "Other App", url: nil, imageURL: nil)), .paired(isNew: true))
        let nameless = String(repeating: "e5", count: 32)
        XCTAssertEqual(pair(nameless, .empty), .paired(isNew: true))

        XCTAssertEqual(SharedStorage.getClientPermissions(forSigner: signer).count, 3)
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: other)?.trustLevel, .low)
        XCTAssertEqual(SharedStorage.getClientPermissions(signer: signer, client: nameless)?.trustLevel, .low)
    }

    func testResolvedRequestDropsItsPendingEntry() {
        let entry = { (id: String, status: String) in
            ActivityEntry(id: id, method: "sign_event", eventKind: 1, clientPubkey: "c",
                          timestamp: Date().timeIntervalSince1970, status: status, errorMessage: nil,
                          signerPubkeyHex: self.signer)
        }
        SharedStorage.logActivity(entry(SharedStorage.pendingActivityId(for: "r1"), "pending"))
        SharedStorage.logActivity(entry(UUID().uuidString, "signed"))
        SharedStorage.removePendingActivity(requestId: "r1")
        XCTAssertEqual(SharedStorage.getActivityLog().map(\.status), ["signed"])
    }

    func testRelativeTimeNeverInTheFuture() {
        let now = Date()
        XCTAssertEqual(RelativeTime.label(now.timeIntervalSince1970 + 0.4, now: now), "now")
        XCTAssertEqual(RelativeTime.label(now.timeIntervalSince1970, now: now), "now")
        XCTAssertFalse(RelativeTime.label(now.timeIntervalSince1970 - 120, now: now).hasPrefix("in "))
    }
}
