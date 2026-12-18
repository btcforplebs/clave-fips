import XCTest
@testable import Clave

/// NIP-46 logout — replay-guard coverage. `isLogoutReplay` is pure, tested
/// directly. The handleRequest gate (which reuses these) is exercised via the
/// async path + manual verification.
final class LightSignerLogoutTests: XCTestCase {

    let testSigner = "logoutSigner"
    let testClient = "logoutClient"

    override func setUp() { super.setUp(); wipeKeys() }
    override func tearDown() { wipeKeys(); super.tearDown() }

    private func wipeKeys() {
        let keys = [
            SharedConstants.connectedClientsKey,
            SharedConstants.clientPermissionsKey,
            SharedConstants.activityLogKey,
            SharedConstants.pendingPairOpsKey,
        ]
        for k in keys { SharedConstants.sharedDefaults.removeObject(forKey: k) }
    }

    private func seedPairedClient() {
        let perms = ClientPermissions(
            pubkey: testClient, trustLevel: .medium, kindOverrides: [:],
            methodPermissions: ClientPermissions.defaultMethodPermissions,
            name: "Test Client", url: nil, imageURL: nil,
            connectedAt: Date().timeIntervalSince1970, lastSeen: Date().timeIntervalSince1970,
            requestCount: 0, signerPubkeyHex: testSigner)
        SharedStorage.saveClientPermissions(perms)
        SharedStorage.setClientRelayUrls(pubkey: testClient, relayUrls: [SharedConstants.relayURL], signer: testSigner)
    }

    private func seedActivityEntry() {
        let entry = ActivityEntry(
            id: "act-1", method: "sign_event", eventKind: 1, clientPubkey: testClient,
            timestamp: Date().timeIntervalSince1970, status: "signed", errorMessage: nil,
            signerPubkeyHex: testSigner)
        SharedStorage.logActivity(entry)
    }

    func testLogoutTeardown_removesPairAndConnectedRow() async {
        seedPairedClient()
        XCTAssertNotNil(SharedStorage.getClientPermissions(signer: testSigner, client: testClient))
        XCTAssertEqual(SharedStorage.getConnectedClients(for: testSigner).count, 1)
        await LightSigner.performLogoutTeardown(signerPubkey: testSigner, senderPubkey: testClient)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: testSigner, client: testClient))
        XCTAssertEqual(SharedStorage.getConnectedClients(for: testSigner).count, 0)
    }

    func testLogoutTeardown_retainsActivityLog() async {
        seedPairedClient(); seedActivityEntry()
        XCTAssertEqual(SharedStorage.getActivityLog(for: testSigner).count, 1)
        await LightSigner.performLogoutTeardown(signerPubkey: testSigner, senderPubkey: testClient)
        XCTAssertEqual(SharedStorage.getActivityLog(for: testSigner).count, 1,
                       "logout must KEEP the activity log (parity with manual unpair)")
    }

    /// There is no push proxy any more: logout removes the pair and queues
    /// nothing to retry against a proxy.
    func testLogoutTeardown_queuesNoProxyUnpair() async {
        seedPairedClient()
        await LightSigner.performLogoutTeardown(signerPubkey: testSigner, senderPubkey: testClient)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: testSigner, client: testClient))
        XCTAssertEqual(SharedStorage.getPendingPairOps().count, 0)
    }

    func testLogoutTeardown_secondCallIsNoOp() async {
        seedPairedClient(); seedActivityEntry()
        await LightSigner.performLogoutTeardown(signerPubkey: testSigner, senderPubkey: testClient)
        await LightSigner.performLogoutTeardown(signerPubkey: testSigner, senderPubkey: testClient)
        XCTAssertNil(SharedStorage.getClientPermissions(signer: testSigner, client: testClient))
        XCTAssertEqual(SharedStorage.getActivityLog(for: testSigner).count, 1)
        XCTAssertEqual(SharedStorage.getPendingPairOps().count, 0)
    }

    /// A response that did not come in on the door has no default relay to
    /// fall back on: FIPS-only never names one, and the relay build only uses
    /// the request's own origin.
    func testOriginRelayURL_neverFallsBackToADefault() {
        XCTAssertNil(LightSigner.originRelayURL(nil))
        XCTAssertNil(LightSigner.originRelayURL("wss://relay.damus.io"))
        XCTAssertNil(LightSigner.originRelayURL(nil, fipsOnly: false))
        XCTAssertNil(LightSigner.originRelayURL("", fipsOnly: false))
        XCTAssertEqual(LightSigner.originRelayURL("wss://relay.damus.io", fipsOnly: false), "wss://relay.damus.io")
    }

    func testIsLogoutReplay_rejectsFramePredatingPairing() {
        // pairing at t=10_000; a replayed logout from a prior session at t=9_000.
        XCTAssertTrue(LightSigner.isLogoutReplay(eventCreatedAt: 9_000, pairingConnectedAt: 10_000))
    }

    func testIsLogoutReplay_acceptsFreshLogout() {
        // logout sent after pairing (plus normal delay) is honored.
        XCTAssertFalse(LightSigner.isLogoutReplay(eventCreatedAt: 10_500, pairingConnectedAt: 10_000))
    }

    func testIsLogoutReplay_toleratesClockSkew() {
        // logout 100s "before" connectedAt (clock skew) within the 300s tolerance is honored.
        XCTAssertFalse(LightSigner.isLogoutReplay(eventCreatedAt: 9_900, pairingConnectedAt: 10_000))
    }
}
