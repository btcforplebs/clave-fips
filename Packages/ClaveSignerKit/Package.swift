// swift-tools-version:5.9
// ClaveSignerKit: Clave FIPS's signer, as the FIPS Node tunnel runs it.
//
// - Sources/ClaveSignerKit/Shared/ are symlinks to the app's own Shared/
//   files (the same set the NSE compiles), so the signer the tunnel runs is
//   byte-for-byte the one Clave tests.
// - FipsBunkerDoor + FipsDoorDispatch: the NIP-46 door (loopback websocket)
//   and its hand-off to LightSigner. ClaveSignerHost: the one public type the
//   tunnel calls. All three now live in the app (Clave/Fips/Door/, locked
//   signing M1) and are symlinked here, like Shared/, until FIPS Node stops
//   running the signer (F2) and this package is deleted (M4).
// - Tests/ClaveSignerKitTests are symlinks to ClaveTests/Door/ the same way.
//
// The FIPS engine is not a dependency: the tunnel splices mesh TCP 4846 to the
// door's loopback port (fipsnode FipsNodeServe) and only bytes cross.
import PackageDescription

let package = Package(
    name: "ClaveSignerKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ClaveSignerKit", targets: ["ClaveSignerKit"])],
    dependencies: [
        .package(url: "https://github.com/21-DOT-DEV/swift-secp256k1.git", exact: "0.23.0"),
    ],
    targets: [
        .target(
            name: "ClaveSignerKit",
            dependencies: [.product(name: "P256K", package: "swift-secp256k1")],
            path: "Sources/ClaveSignerKit"
        ),
        .testTarget(name: "ClaveSignerKitTests", dependencies: ["ClaveSignerKit"]),
    ]
)
