import Foundation

#if DEBUG

/// Fake but realistic FIPS Node status for the design phase. Keys are random
/// throwaway npubs (valid bech32, nobody's account); transport addresses use
/// the RFC 5737 documentation ranges. Latency jitters a little on each
/// snapshot so the screens look alive in a recording.
struct MockFipsStatusSource: FipsStatusSource {
    var state: FipsMeshStatus.Reachability

    func snapshot() async -> FipsMeshStatus {
        switch state {
        case .unreachable:
            return .unreachable
        case .stopped:
            var s = Self.running()
            s.reachability = .stopped
            s.peers = []
            s.uptime = 0
            return s
        case .running:
            return Self.running()
        }
    }

    /// The sample node's npub (also stands in for FIPS Node in DEBUG stills).
    static let nodeNpub = "npub1jtxgl02s405vcgrh2f7nhnc4glsnx2ju7afwhmq43uaxpgc8n4hqp7mfsu"

    static let discoveryRelays = [
        "wss://offchain.pub",
        "wss://relay.damus.io",
        "wss://nos.lol",
        "wss://relay.primal.net",
    ]

    static func running(now: Date = .now) -> FipsMeshStatus {
        func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
        func jitter(_ ms: Int) -> Int { max(1, ms + Int.random(in: -(ms / 8 + 1)...(ms / 8 + 1))) }
        typealias Seen = FipsMeshPeer.AdvertSighting

        let peers: [FipsMeshPeer] = [
            FipsMeshPeer(
                npub: "npub18pk6lrg5aghzujmhawxdflg246yp0jlfjpmyqya689wug7w9w5fqyk0ay2",
                displayName: "FIPS test-c (join.fips.network)",
                link: .up, transport: .udp, transportAddress: "203.0.113.24:2121",
                origin: .recommended, srttMs: jitter(42),
                linkedSince: ago(3 * 3600 + 14 * 60), lastSeen: ago(1),
                bytesIn: 4_812_330, bytesOut: 1_204_118,
                advertRelays: [Seen(relay: "wss://offchain.pub", seenAt: ago(9 * 60))]),
            FipsMeshPeer(
                npub: "npub1wdfc0k24upe4t9s8490rxc7tudta4y0s4cn00wls3hf4gyn79c3sqr8evx",
                displayName: "FIPS test-f (join.fips.network)",
                link: .up, transport: .tcp, transportAddress: "198.51.100.7:443",
                origin: .recommended, srttMs: jitter(118),
                linkedSince: ago(3 * 3600 + 13 * 60), lastSeen: ago(2),
                bytesIn: 902_441, bytesOut: 377_020,
                advertRelays: [
                    Seen(relay: "wss://offchain.pub", seenAt: ago(9 * 60)),
                    Seen(relay: "wss://nos.lol", seenAt: ago(41 * 60)),
                ]),
            FipsMeshPeer(
                npub: "npub15dmayhvq9kc72pwm858awap930e7udef3lepvuc75tpzefsgld7qg9x9gj",
                displayName: nil,
                link: .up, transport: .udp, transportAddress: "192.0.2.180:51820",
                origin: .discovered, srttMs: jitter(67),
                linkedSince: ago(48 * 60), lastSeen: ago(4),
                bytesIn: 211_904, bytesOut: 98_355,
                advertRelays: [
                    Seen(relay: "wss://relay.damus.io", seenAt: ago(52 * 60)),
                    Seen(relay: "wss://nos.lol", seenAt: ago(55 * 60)),
                    Seen(relay: "wss://relay.primal.net", seenAt: ago(2 * 3600)),
                ]),
            FipsMeshPeer(
                npub: "npub1053zgd08rkhpy04waqugrxduhdgrrftlp9tuuszrgurpp5zuv2gsc9anqw",
                displayName: "pad",
                link: .up, transport: .lan, transportAddress: "[fe80::1c2a:9ff:fe31:7b10]:2121",
                origin: .nearby, srttMs: jitter(6),
                linkedSince: ago(12 * 60), lastSeen: ago(0),
                bytesIn: 64_210, bytesOut: 59_877,
                advertRelays: []),
            FipsMeshPeer(
                npub: "npub1s6ht5vxl86qm6cncy2xwlkk04pjgy09y2dvwx5gawrur3d054fzspq4arv",
                displayName: nil,
                link: .connecting, transport: .udp, transportAddress: "203.0.113.90:2121",
                origin: .discovered, srttMs: nil,
                linkedSince: nil, lastSeen: ago(8),
                bytesIn: 0, bytesOut: 1_480,
                advertRelays: [Seen(relay: "wss://relay.primal.net", seenAt: ago(70))]),
            FipsMeshPeer(
                npub: "npub19tuqz8tnn0ju24nns9cu6yezdx63mzjm7hzvrpm0deka8xzee5eqj3pnl7",
                displayName: nil,
                link: .stale, transport: .udp, transportAddress: "198.51.100.212:2121",
                origin: .discovered, srttMs: 340,
                linkedSince: ago(2 * 3600), lastSeen: ago(74),
                bytesIn: 120_330, bytesOut: 88_002,
                advertRelays: [
                    Seen(relay: "wss://nos.lol", seenAt: ago(3 * 3600)),
                    Seen(relay: "wss://relay.damus.io", seenAt: ago(5 * 3600)),
                ]),
        ]

        return FipsMeshStatus(
            reachability: .running,
            nodeNpub: Self.nodeNpub,
            meshAddress: "fd62:cb13:cbed:7cd5:417:c36a:9156:d19e",
            uptime: 3 * 3600 + 15 * 60,
            mtu: 1280,
            peers: peers,
            discoveryRelays: discoveryRelays,
            asOf: now)
    }
}

#if DEBUG
/// Fake paired apps for design stills (`MESHIGN_MOCK_PAIRED=1`). Never saved.
enum MockPairedApps {
    static func clients(signer: String, now: Date = .now) -> [ConnectedClient] {
        let t = now.timeIntervalSince1970
        return [
            ConnectedClient(pubkey: "5c8a1f0e9b2d47a3c6e1f08d93b7a2e4c5d6f7081a2b3c4d5e6f708192a3b4c5",
                            name: "Nostr Vault", firstSeen: t - 9 * 86400, lastSeen: t - 3 * 60,
                            requestCount: 412, signerPubkeyHex: signer),
            ConnectedClient(pubkey: "a3e9d1c27b4f5068e1d2c3b4a5968778695a4b3c2d1e0f1a2b3c4d5e6f7a8b9c",
                            name: "Coracle", firstSeen: t - 4 * 86400, lastSeen: t - 2 * 3600,
                            requestCount: 87, signerPubkeyHex: signer),
            ConnectedClient(pubkey: "0f1e2d3c4b5a69788796a5b4c3d2e1f00112233445566778899aabbccddeeff0",
                            name: "Zap.stream", firstSeen: t - 2 * 86400, lastSeen: t - 26 * 3600,
                            requestCount: 9, signerPubkeyHex: signer),
        ]
    }
}
#endif
#endif
