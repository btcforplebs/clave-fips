import Foundation

/// The spec's pre-bind link (§1.1): `meshign://connect?client=<hex>[&name=…]`.
/// `client` is the app's NIP-46 client pubkey (64 hex). A link naming a relay,
/// a repeated `client`, or a client that isn't a pubkey is not a pre-bind link.
/// `return=` is ignored here; `ConnectHandoff` reads it for the same-phone handoff.
struct PreBindLink: Equatable {
    let client: String
    /// The name the link gives itself, cleaned. Never verified on Scan/Paste:
    /// there is no opener to check, so the card says "calls itself".
    let name: String?

    init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: s),
              c.scheme?.lowercased() == "meshign", c.host?.lowercased() == "connect",
              c.path.isEmpty || c.path == "/" else { return nil }
        let items = c.queryItems ?? []
        guard !items.contains(where: { $0.name.lowercased() == "relay" }) else { return nil }
        let clients = items.filter { $0.name.lowercased() == "client" }
        guard clients.count == 1, let hex = clients[0].value?.lowercased(),
              hex.utf8.count == 64,
              hex.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) })
        else { return nil } // ASCII 0-9a-f only: Character.isHexDigit takes fullwidth digits
        client = hex
        name = Self.clean(items.first { $0.name.lowercased() == "name" }?.value)
    }

    /// Letters, digits and a little plain punctuation, one line, at most 40
    /// characters; nil when nothing is left (`LightSigner.cleanClientName`).
    static func clean(_ raw: String?) -> String? { LightSigner.cleanClientName(raw) }

    /// 'An app that calls itself "<name>"', or "An app" with no name.
    var label: String { name.map { "An app that calls itself \"\($0)\"" } ?? "An app" }
    var shortClient: String { "\(client.prefix(8))…\(client.suffix(8))" }

    enum Outcome: Equatable { case allowed, alreadyAllowed, capReached }

    /// Pre-binds this client for `signer` (§1.1): a fresh secret that only
    /// this client can use, until it expires (`SharedStorage.bunkerSecretTTL`).
    /// Nothing is granted yet. The app still has to scan Meshign's QR and
    /// `connect` with that secret; the pairing is made then, as for any
    /// bunker connect. An existing pairing is left as it is.
    @discardableResult
    func allow(signer: String) -> Outcome {
        switch SharedStorage.preBind(client: client, signer: signer) {
        case .bound: .allowed
        case .alreadyPaired: .alreadyAllowed
        case .capReached: .capReached
        }
    }
}


/// The same-phone handoff (spec §1.1): Nostr Vault opens
/// `meshign://connect?client=<hex>&name=…&return=nostrvault://signer`.
/// Meshign asks, pre-binds that client on Allow, then opens
/// `nostrvault://signer?link=<FIPS bunker link>`.
///
/// Audit rules kept (Tron #3, #13): the link carries the secret that is bound
/// to this client only, and it stops working after `bunkerSecretTTL` (10 min).
/// A stolen return URL is useless to any other client key, but not to an app
/// that both opened the link with its own key and owns `nostrvault://`: iOS
/// doesn't say which app gets a custom scheme two apps claim. So the pairing
/// starts at `.low` (audit round 2, M1). The only return accepted is
/// `DeeplinkRouter.allowedReturn`.
struct ConnectHandoff: Identifiable, Equatable {
    let id = UUID()
    let link: PreBindLink
    let returnURL: URL

    init?(_ url: URL) {
        guard let link = PreBindLink(url.absoluteString),
              let ret = DeeplinkRouter.meshignReturn(url) else { return nil }
        self.link = link
        self.returnURL = ret
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    enum Result: Equatable {
        /// Open this URL: the return with the bunker link in `link=`.
        case open(URL)
        /// The account's app cap is full; nothing was stored or returned.
        case capReached
        /// No FIPS node key to put in the link (FIPS Node not running).
        case nodeOff
        /// The pre-bind didn't hold (another bind or rotate raced it).
        case notBound
    }

    /// Runs `PreBindLink.allow` for `signer`, then builds the return.
    /// New client: the link's secret is the one bound to this client, read
    /// back from the stored pre-bind so it can never be an unbound one.
    /// Already paired: the link has no secret (reconnect needs none), so the
    /// return never hands out a secret another app could use.
    func complete(signer: String, nodeNpub: String, now: Date = Date()) -> Result {
        guard !nodeNpub.isEmpty else { return .nodeOff }
        switch link.allow(signer: signer) {
        case .capReached:
            return .capReached
        case .alreadyAllowed:
            guard let bunker = FipsPairing.bunkerURI(signerPubkey: signer, nodeNpub: nodeNpub, secret: ""),
                  var c = URLComponents(string: bunker) else { return .nodeOff }
            c.queryItems = c.queryItems?.filter { $0.name != "secret" }
            guard let noSecret = c.string else { return .nodeOff }
            return .open(Self.returnURL(returnURL, bunker: noSecret))
        case .allowed:
            guard let bind = SharedStorage.pendingPreBind(for: signer, now: now),
                  bind.client == link.client,
                  let bunker = FipsPairing.bunkerURI(signerPubkey: signer, nodeNpub: nodeNpub,
                                                     secret: bind.secret)
            else { return .notBound }
            return .open(Self.returnURL(returnURL, bunker: bunker))
        }
    }

    /// `<return>?link=<bunker>`, the bunker link fully percent-encoded
    /// (only RFC 3986 unreserved characters left bare) so its own `?`, `&`
    /// and `=` stay inside the one `link` value.
    static func returnURL(_ ret: URL, bunker: String) -> URL {
        let unreserved = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let value = bunker.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
        var c = URLComponents(url: ret, resolvingAgainstBaseURL: false)!
        c.percentEncodedQuery = "link=\(value)"
        return c.url!
    }
}
