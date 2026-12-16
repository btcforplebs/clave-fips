import Foundation
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "fips-door")

/// One door request through `LightSigner`, as the foreground relay
/// subscription does it, but answered on the door (`FipsResponseRoute`).
nonisolated enum FipsDoorDispatch {
    static func process(_ ev: [String: Any], signerPubkey: String) async {
        guard let nsec = SharedKeychain.loadNsec(for: signerPubkey),
              let privateKey = try? Bech32.decodeNsec(nsec) else {
            logger.error("[door] no key for \(signerPubkey.prefix(8), privacy: .public)")
            return
        }
        let budget = ForegroundRelaySubscription.perEventBudgetSeconds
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
        await MainActor.run {
            NotificationCenter.default.post(name: .signingCompleted, object: nil)
            if let result, result.status == "pending", let requestId = result.pendingRequestId {
                let queued = SharedStorage.getPendingRequests().first(where: { $0.id == requestId })
                PendingApprovalBanner.schedule(
                    requestId: requestId,
                    clientPubkey: result.clientPubkey,
                    method: result.method,
                    eventKind: result.eventKind,
                    v3Kind: queued?.v3Kind,
                    v3Scope: queued?.v3Scope
                )
            }
        }
    }
}
