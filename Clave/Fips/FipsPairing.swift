import Foundation

/// The FIPS form of a NIP-46 bunker link. It names no relay:
///
///     bunker://<signer-pubkey-hex>?fips=<node-npub>&fips_addr=<ip:port>&secret=<s>
///
/// `fips` is the signer's FIPS node (its own key, never the Nostr key).
/// `fips_addr` (repeatable) is a UDP address the client dials directly; with
/// none, the client finds the node through the mesh. Pure, for tests.
nonisolated enum FipsPairing {
    static func bunkerURI(signerPubkey: String, nodeNpub: String, addrs: [String], secret: String) -> String {
        var c = URLComponents()
        c.scheme = "bunker"
        c.host = signerPubkey
        var items = [URLQueryItem(name: "fips", value: nodeNpub)]
        items += addrs.map { URLQueryItem(name: "fips_addr", value: $0) }
        items.append(URLQueryItem(name: "secret", value: secret))
        c.queryItems = items
        // "bunker://host?..." — URLComponents writes "bunker://<host>?…"
        return c.string ?? "bunker://\(signerPubkey)"
    }

    /// `host:port` for each address, IPv6 bracketed.
    static func addrs(ips: [String], port: UInt16) -> [String] {
        ips.map { $0.contains(":") ? "[\($0)]:\(port)" : "\($0):\(port)" }
    }
}
