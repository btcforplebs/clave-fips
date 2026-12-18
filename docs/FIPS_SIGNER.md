# Clave FIPS: the signer runs on the phone's FIPS node

> **Superseded (F2/M4, 2026-12-18).** FIPS Node no longer runs a signer, and
> the shared Keychain group and `ClaveSignerKit` are gone. Meshign signs in
> its own app with its own Keychain; FIPS Node's parked service serves mesh
> TCP 4846 to it (`docs/LOCKED_SIGN_PARK_WIRE.md`). Kept for history.

Clave FIPS has no node of its own and no relay. The **FIPS Node** app
(btcforplebs fips-apple) runs the phone's one FIPS node in its packet
tunnel. The signer is a service on that node, inside the tunnel. Because of
that, it signs while the phone is locked and Clave is closed, it reaches
other networks through the node's peers, and it never needs a second VPN.

```
NIP-46 client ── its FIPS node ── mesh (peers, public nodes) ── phone's node (FIPS Node tunnel)
                                                                  └─ mesh TCP 4846 → 127.0.0.1 door → LightSigner
```

## Pieces

| Where | What |
|---|---|
| `Packages/ClaveSignerKit` | What the tunnel runs: `ClaveSignerHost` (public), the NIP-46 door (`FipsBunkerDoor`, NIP-01 subset on 127.0.0.1) and `FipsDoorDispatch`. `Sources/ClaveSignerKit/Shared/` holds symlinks to this app's `Shared/` (the files the NSE builds), so the tunnel signs with exactly the code Clave tests. |
| fips-apple `app/Tunnel/SignerService.swift` | After its node is up, the tunnel starts `ClaveSignerHost` and serves mesh TCP 4846 from the door's loopback port (`FipsNodeServe`: the node ends that TCP itself, because the tunnel's own sockets bypass its tunnel). |
| `Clave/Fips/FipsSignerNode.swift` | The app side: asks FIPS Node's bridge (UDP 127.0.0.1:4240, `status`) for the node npub for the pairing link, and sends replies it signs after a tap to the tunnel (`FipsOutbox`). |
| `Shared/SharedKV.swift` | The signer's state (clients, permissions, pending requests, activity) in the Keychain, not App Group UserDefaults. `SharedSignal`: Darwin notifications between the two apps. |

## Keys

- The **account nsecs** stay where Clave keeps them: Keychain group
  `<team>.dev.nostr.clavefips.shared`, readable after first unlock, this
  device only. Clave, its NSE and the FIPS Node **tunnel** carry that group.
  The FIPS Node app does not. No App Group is needed. A Keychain access group
  needs no portal step, because every profile on the team allows
  `<team>.*`. Both apps must therefore be signed by the same team.
- The **node key** is FIPS Node's own, kept in its own group. Clave never
  sees it.
- The engine (Rust, C ABI) gets the node key at start and nothing else
  after that. The door hands opaque event JSON to `LightSigner`, which reads
  one nsec per request. Every byte on the mesh is NIP-44 ciphertext.
- If the node key is one of the account keys, `ClaveSignerHost.start`
  refuses and the signer stays off.

## Pairing link

```
bunker://<signer-pubkey-hex>?fips=<node-npub>&fips_port=4846&secret=<s>
```

The link carries no IP address. A client reaches the node by npub over its
own FIPS node. Merged Nostr Vault (#3816/#3819) still expects `fips_addr=`
and dials mesh port 80, so it needs a small change to use `fips_port` and to
route by npub.

## Approvals

- **Trusted clients:** the request is signed inside the tunnel, with no UI.
- **Requests that need a tap:** they are queued in `SharedKV`. The tunnel
  signals `SharedSignal.pending`, and Clave shows the request when opened.
  Approve signs it in the app. The reply goes to `FipsOutbox` and the app
  signals the tunnel, whose door hands the reply to the client that proved
  it. The door also flushes the outbox on each new connection, in case a
  signal was missed. Replies older than 120 s are dropped.
- The tunnel posts no lock-screen alert in v1, because it would carry FIPS
  Node's name and open FIPS Node.

## Proof (simulator, 2026-12-16)

- A stand-in for the tunnel process (an app with the tunnel's two Keychain
  groups and its `ClaveKeychainGroup` Info key, running fipsnode, the bridge
  and `SignerService.swift`) ran next to Clave FIPS in one simulator.
- A middle node and a client node ran on the Mac under
  `sandbox-exec` with loopback-only networking, and the client linked only to
  the middle node.
- A go-nostr NIP-46 client signed kind 1 (25 ms) and kind 5 (held for a tap,
  approved through `performApprove`, delivered through the outbox, 132 ms).
- With Clave's group removed from the stand-in, it saw 0 accounts and the
  client got no answer.

Debug hooks: `CLAVE_TEST_NSEC` and `CLAVE_TEST_APPROVE_ALL=1`
(`FipsTestHooks.swift`).
