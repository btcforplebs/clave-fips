import Foundation
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "fips-door")

/// One door request through `LightSigner`, as the foreground relay
/// subscription does it, but answered on the door (`FipsResponseRoute`).
/// Runs where the door runs: inside the FIPS Node tunnel. The nsec is read
/// from the shared Keychain group here, per request, and nowhere else in
/// that process.
nonisolated enum FipsDoorDispatch {
    static func process(_ ev: [String: Any], signerPubkey: String) async {
        guard let nsec = SharedKeychain.loadNsec(for: signerPubkey),
              let privateKey = try? Bech32.decodeNsec(nsec) else {
            logger.error("[door] no key for \(signerPubkey.prefix(8), privacy: .public)")
            return
        }
        let budget = perEventBudgetSeconds
        let result: LightSigner.RequestResult? = await withTaskGroup(of: LightSigner.RequestResult?.self) { group in
            group.addTask {
                try? await LightSigner.handleRequest(
                    privateKey: privateKey,
                    requestEvent: ev,
                    skipProtection: false,
                    responseRelayUrl: FipsResponseRoute.doorURL
                )
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: budget * 1_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
        logger.notice("[door] \(result?.method ?? "timeout", privacy: .public) -> \(result?.status ?? "timeout", privacy: .public)")
        if let onResult { await onResult(result) }
    }

    /// Same budget as the app's foreground relay subscription
    /// (`ForegroundRelaySubscription.perEventBudgetSeconds`).
    static let perEventBudgetSeconds: UInt64 = 30

    /// What the host does after each request: the FIPS Node tunnel signals
    /// the Clave app when one waits for a tap (`SharedSignal.pending`).
    /// Set once, before the door starts.
    nonisolated(unsafe) static var onResult: (@Sendable (LightSigner.RequestResult?) async -> Void)?
}
