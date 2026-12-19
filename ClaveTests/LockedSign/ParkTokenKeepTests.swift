import XCTest
@testable import Clave

/// The FIPS Node keeps serving the app that registered last, even after it
/// is turned off and on (meshign#33), and hands its held requests only to
/// that registration's token. So the token lives in Meshign's Keychain group,
/// which outlives a reinstall, not in UserDefaults, which doesn't.
@MainActor
final class ParkTokenKeepTests: XCTestCase {
    private let keys = ["lockedSign.port", "lockedSign.token", "lockedSign.waitKey"]

    override func tearDown() async throws {
        LockedSign.savedRegistration = nil
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    func testTheParkTokenIsKeptInTheKeychainNotUserDefaults() {
        LockedSign.savedRegistration = ParkWire.Registration(port: 51234, token: "tok-1", waitKey: "wk-1")
        XCTAssertEqual(SharedConstants.sharedDefaults.string(forKey: "lockedSign.token"), "tok-1")
        XCTAssertEqual(SharedConstants.sharedDefaults.integer(forKey: "lockedSign.port"), 51234)
        XCTAssertNil(UserDefaults.standard.string(forKey: "lockedSign.token"))
        XCTAssertEqual(LockedSign.savedRegistration?.token, "tok-1")
        XCTAssertEqual(LockedSign.savedRegistration?.waitKey, "wk-1")
        LockedSign.savedRegistration = nil
        XCTAssertNil(SharedConstants.sharedDefaults.string(forKey: "lockedSign.token"))
    }

    func testATokenSavedByAnOlderBuildMovesToTheKeychain() {
        LockedSign.savedRegistration = nil
        UserDefaults.standard.set(4321, forKey: "lockedSign.port")
        UserDefaults.standard.set("old-tok", forKey: "lockedSign.token")
        XCTAssertEqual(LockedSign.savedRegistration?.token, "old-tok")
        XCTAssertEqual(LockedSign.savedRegistration?.port, 4321)
        XCTAssertEqual(SharedConstants.sharedDefaults.string(forKey: "lockedSign.token"), "old-tok")
        XCTAssertNil(UserDefaults.standard.string(forKey: "lockedSign.token"), "moved, not copied")
    }
}
