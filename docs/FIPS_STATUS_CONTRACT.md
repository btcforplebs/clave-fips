# FIPS status contract: what FIPS Node exposes, how Meshign reads it

Status: **draft for review** (Meshign side only; fips-apple is Tal's and is not
changed by this branch). Meshign's FIPS screens read `FipsStatusSource`
(`Clave/Fips/FipsMeshStatus.swift`); today that is `MockFipsStatusSource`.
This doc is what the real source needs from the FIPS Node tunnel.

## Choice: a new op on the existing loopback bridge (not the Keychain)

Meshign already talks to the tunnel's bridge: UDP `127.0.0.1:4240`, one JSON
datagram per request, `status` for the node npub (fips-apple
`docs/BRIDGE_CONTRACT.md`, `FipsNodeBridge` in `Clave/Fips/FipsSignerNode.swift`).
The peer view goes there too, as a new read-only op, `mesh`.

Why not a status blob in a Keychain group shared with the tunnel (the
old `dev.nostr.clavefips.shared`, removed in M4/F2):

- That group holds the nsecs and the signer's state. Giving the tunnel a
  writer that runs every few seconds next to them widens what can go wrong
  with key material, for data that isn't secret.
- A blob goes stale silently when the tunnel dies; a bridge call that gets no
  answer in ~1 s *is* the "FIPS Node not running" signal Meshign already uses.
- Keychain writes from a Network Extension cost battery when polled; the
  bridge only works when a FIPS screen is open (Meshign polls every 5 s, only
  while visible).
- Any other app (Nostr Vault) can use the same op.

Same trust rules as `status`: loopback only, answers anyone on the device, so
it carries **nothing secret**: public keys, relay URLs, counters.

## Request

```json
{"v":1,"op":"mesh","app":"Meshign","page":0}
```

`page` starts at 0. Replies stay under the bridge's 8192-byte cap; when peers
don't fit, the reply has `"next_page":1`. Meshign reads pages until there is
no `next_page` (cap 8 pages).

## Reply

```json
{"v":1,"op":"mesh","ok":"mesh","running":true,
 "npub":"npub1…","address":"fd62:…","mtu":1280,"uptime_s":11700,
 "as_of_ms":1797520000000,
 "discovery_relays":["wss://offchain.pub","wss://relay.damus.io"],
 "peers_total":6,
 "peers":[
   {"npub":"npub1…","display_name":"FIPS test-c (join.fips.network)",
    "link":"up","transport":"udp","transport_addr":"203.0.113.24:2121",
    "origin":"recommended","srtt_ms":42,
    "linked_at_ms":1797508300000,"last_seen_ms":120,
    "bytes_in":4812330,"bytes_out":1204118,
    "advert_relays":[{"relay":"wss://offchain.pub","seen_at_ms":1797519460000}]}
 ]}
```

| Key | Meaning | Meshign shows |
|---|---|---|
| `running` | Node up. `false` comes alone (tunnel up, node stopped). | "FIPS Node is off" |
| `npub` | The node's **mesh key**. Never an account key. | "NODE KEY" badge, never as the user's address |
| `address`, `mtu`, `uptime_s` | As in `status`. | FIPS node › This node |
| `as_of_ms` | When the node took the snapshot. | staleness check |
| `discovery_relays` | Relays the node reads kind 37195 adverts from (`advert_relays` config). | Discovery relays |
| `peers[].link` | `up` (handshake done), `connecting` (dialing/handshake), `stale` (no traffic past the idle mark, about to drop). | dot colour + label |
| `peers[].transport` | `udp`, `tcp`, `ble`, `lan`. | Transport |
| `peers[].origin` | `recommended` (public bootstrap pick), `discovered` (from an advert), `nearby` (LAN/BLE). | "Why this peer" |
| `peers[].srtt_ms` | Smoothed RTT; missing until the first sample. | latency, colour by <80 / <200 / more |
| `peers[].linked_at_ms`, `last_seen_ms` | Handshake time (epoch ms); ms since last packet (same as `status`). | "for 48 min", "Last heard" |
| `peers[].bytes_in/out` | Since link up. Optional. | Received / Sent |
| `peers[].advert_relays` | Relays this peer's 37195 advert was **seen on**, newest first, with when. Empty for `nearby`. | "Found on" |

Unknown keys are ignored; missing optional keys hide their row. Same error
shapes as the bridge (`read_error` = "no peer feed", not "no peers").

## What the tunnel needs that it doesn't have today

1. **Relay of origin per advert.** The engine's `CachedOverlayAdvert`
   (`rust/engine/src/crates/fips/src/nostr/machine/types.rs`) keeps author,
   advert, `created_at`, `valid_until_ms`, but not which relay delivered it;
   `runtime.rs` has `relay_url` in hand at `admit_event`. Record a small set
   `relay -> last seen_at` per cached advert (cap ~8 relays) and expose it.
2. **`origin`** per peer: the tunnel knows which peers came from
   `PublicBootstrap.pick`, which from a Nostr advert dial, which from
   Nearby/LAN.
3. **`link` state** for peers not yet authenticated (`connecting`) and the
   idle/`stale` mark; `status` today lists only authenticated peers.
4. Paging, since six peers with relay lists can pass 8 KB.

Note on wording: today's peers are not random in the strict sense (the two
recommended nodes are an FNV-1a pick from the node npub, then whatever
adverts turn up). The UI says "picked automatically, none pinned", which is
true either way.

## How Meshign reads it

- `BridgeFipsStatusSource: FipsStatusSource` sends `mesh` with a 1 s timeout,
  pages, maps to `FipsMeshStatus`. No answer -> `.unreachable`;
  `running:false` -> `.stopped`.
- Falls back to `status` (no relays/origin) when `mesh` gets no reply but
  `status` does, so an older FIPS Node still shows peers and latency.
- `FipsMeshStore` polls every 5 s only while a FIPS screen is visible.
- The node key is read, shown and copied; it is never used to sign and never
  stored as an account. The nsec never goes to the bridge.
- Mock stays behind `#if DEBUG` + `MESHIGN_MOCK_FIPS` for stills and tests.
