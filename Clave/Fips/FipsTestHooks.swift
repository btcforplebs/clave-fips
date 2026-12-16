import Foundation

#if DEBUG
/// Debug-only hooks for the simulator proof (`scripts/fips-e2e/`):
/// - `CLAVE_TEST_NSEC`: import this throwaway key at launch if no account exists.
/// - Once the node is up, the pairing link is written to
///   `Documents/fips-bunker-uri.txt` in the app container.
/// Never set in a release build: the whole file is DEBUG.
@MainActor
enum FipsTestHooks {
    static func run(_ appState: AppState) {
        let env = ProcessInfo.processInfo.environment
        if let nsec = env["CLAVE_TEST_NSEC"], !nsec.isEmpty, !appState.isKeyImported {
            _ = try? appState.addAccount(nsec: nsec)
        }
        guard env["CLAVE_TEST_NSEC"] != nil else { return }
        Task { @MainActor in
            await FipsSignerNode.shared.start()
            for _ in 0..<50 {
                if let uri = appState.bunkerURI(for: appState.signerPubkeyHex), !uri.isEmpty {
                    let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    try? uri.write(to: dir.appendingPathComponent("fips-bunker-uri.txt"), atomically: true, encoding: .utf8)
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }
}
#endif
