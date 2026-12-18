import Foundation

/// Pure routing function for incoming URL deeplinks. Maps a URL +
/// current AppState.accounts.count to a routing decision the AppState
/// observer can act on. Pure for testability — no side effects.
enum DeeplinkRouter {

    enum Outcome: Equatable {
        /// Single-account: route directly to ApprovalSheet.
        case approve(NostrConnectParser.ParsedURI)
        /// Multi-account: route to ConnectAccountPicker first.
        case pickAccount(NostrConnectParser.ParsedURI)
        /// Zero accounts: stash the parsed URI through onboarding so a
        /// brand-new user (deep-linked from a partner "Sign in with Clave"
        /// button) keeps the connect request across key creation/import,
        /// instead of it being dropped.
        case stashForOnboarding(NostrConnectParser.ParsedURI)
        /// `meshign://connect?client=<hex>&return=nostrvault://signer`: the
        /// same-phone FIPS sign-in handoff (spec §1.1). Only routed when its
        /// one `return` is exactly `nostrvault://signer`; the app shows the
        /// Allow sheet, pre-binds the client and opens the return.
        case meshignConnect(URL)
        /// No-op (clave:// without connect?uri=, malformed URIs, unsupported
        /// schemes, non-clave.casa hosts).
        case ignore

        static func == (lhs: Outcome, rhs: Outcome) -> Bool {
            switch (lhs, rhs) {
            case (.ignore, .ignore): return true
            case (.approve(let a), .approve(let b)): return a.id == b.id
            case (.pickAccount(let a), .pickAccount(let b)): return a.id == b.id
            case (.stashForOnboarding(let a), .stashForOnboarding(let b)): return a.id == b.id
            case (.meshignConnect(let a), .meshignConnect(let b)): return a == b
            default: return false
            }
        }
    }

    /// The one return a `meshign://connect` handoff may name. Anything else
    /// (another scheme, host, path, query, port, user, fragment, or case
    /// trick) is refused, so the bunker link only goes back to Nostr Vault.
    static let allowedReturn = "nostrvault://signer"

    /// The handoff's `return`, when the link has exactly one and it is
    /// exactly `allowedReturn`; nil otherwise.
    static func meshignReturn(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "meshign", url.host?.lowercased() == "connect",
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.path.isEmpty || c.path == "/" else { return nil }
        let returns = (c.queryItems ?? []).filter { $0.name.lowercased() == "return" }
        guard returns.count == 1, returns[0].value == allowedReturn else { return nil }
        return URL(string: allowedReturn)
    }

    static func route(url: URL, accountCount: Int, fipsOnly: Bool = FipsOnly.enabled) -> Outcome {
        // meshign:// is the FIPS sign-in handoff, so FIPS-only keeps it.
        if url.scheme?.lowercased() == "meshign" {
            return meshignReturn(url) != nil ? .meshignConnect(url) : .ignore
        }
        // FIPS-only: nostrconnect:// and its clave.casa / clave:// wrappers
        // all pair over relays, so every one is refused.
        if fipsOnly { return .ignore }
        switch url.scheme {
        case "nostrconnect":
            return routeNostrconnect(parsed: try? NostrConnectParser.parse(url.absoluteString),
                                     accountCount: accountCount)
        case "https":
            // Universal Links — clave.casa/connect/?uri=<encoded-nostrconnect>
            // Note: URL.path strips trailing slashes, so /connect/ → /connect.
            guard url.host == "clave.casa",
                  url.path == "/connect",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let uriParam = components.queryItems?.first(where: { $0.name == "uri" })?.value,
                  !uriParam.isEmpty else {
                return .ignore
            }
            // queryItems already URL-decodes the value — parse it directly
            return routeNostrconnect(parsed: try? NostrConnectParser.parse(uriParam),
                                     accountCount: accountCount)
        case "clave":
            // Reserved scheme. The ONLY handled form is
            // clave://connect?uri=<encoded-nostrconnect> — the partner /connect
            // fallback page's "Installed? Open Clave" re-fire button (same-domain
            // Universal Links deliberately don't fire, and JS can't re-fire one).
            // For a custom scheme, "connect" is the host, not a path. Anything
            // else under clave:// stays a no-op.
            guard url.host == "connect",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let uriParam = components.queryItems?.first(where: { $0.name == "uri" })?.value,
                  !uriParam.isEmpty else {
                return .ignore
            }
            return routeNostrconnect(parsed: try? NostrConnectParser.parse(uriParam),
                                     accountCount: accountCount)
        default:
            return .ignore
        }
    }

    private static func routeNostrconnect(parsed: NostrConnectParser.ParsedURI?,
                                           accountCount: Int) -> Outcome {
        guard let parsed else { return .ignore }
        if accountCount <= 0 { return .stashForOnboarding(parsed) }
        if accountCount == 1 { return .approve(parsed) }
        return .pickAccount(parsed)
    }
}
