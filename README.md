# Meshign

**A NIP-46 signer for iPhone that works only over the FIPS mesh. It uses no relays, no push servers and no relay fallback.**

> **Beta.** The signer work is on [open pull requests](https://github.com/btcforplebs/meshign/pulls) and isn't on `main` yet. Try it with a secondary key.

Meshign keeps your Nostr secret key (nsec) in the iPhone Keychain and signs for other Nostr apps. Requests come in over the FIPS mesh, not through a Nostr relay or a push proxy, so no relay or push server sits between the app that asks and the phone that signs. Mesh nodes on the route forward only encrypted packets.

Meshign is built on [Clave](https://github.com/DocNR/clave) by DocNR. See [Credit](#credit-and-license).

## How it works

```
Nostr app ── its FIPS node ── FIPS mesh ── your phone's FIPS node (FIPS Node app, VPN tunnel)
                                              └─ mesh TCP 4846 → Meshign's signer → reply
```

- **It runs inside the FIPS Node tunnel.** Meshign has no node of its own. The FIPS Node app runs the phone's one FIPS node in its VPN tunnel, and Meshign's signer runs as a service on that node, on mesh port 4846.
- **It signs while the phone is locked.** The tunnel keeps running when Meshign is closed and the screen is off, so trusted apps get their answers without you opening anything.
- **The nsec stays in the Keychain.** Your account keys are stored in a Keychain group that Meshign shares with the FIPS Node tunnel. They are readable after first unlock, on this device only, and are never synced to iCloud or put in backups. The keys are never sent over the mesh. Only NIP-44 ciphertext is.
- **The node has its own key.** The FIPS node's key belongs to FIPS Node, and Meshign never sees it. Meshign refuses to start if the node key is the same as one of your account keys.
- **You still approve what matters.** Each paired app gets a trust level (Full, Medium or Low) and per-kind rules. A request that needs your tap waits in Meshign's inbox. You approve it in the app, and the reply goes back over the mesh.

## Pair an app

1. Install **FIPS Node** and turn it on.
2. Open Meshign, create or import an account, and tap **Connect**.
3. Copy the link or show its QR code. It looks like this:

   ```
   bunker://<signer-pubkey-hex>?fips=<node-npub>&fips_port=4846&secret=<one-time-secret>
   ```

4. Paste it into the other app's "Connect with bunker" field. The app needs FIPS running on its device too.

The link carries no IP address and no relay. The `secret` works once and then changes.

`nostrconnect://` links are refused, because they go through relays.

### Apps that work with it

| App | What it is | Status |
|---|---|---|
| Nostr Vault | Nostr client that reads `bunker://…?fips=` links | Works |
| Amber Mesh Bunker | Android FIPS signer that gives out the same `bunker://…?fips=` link | In review |
| fips-signer-kit | A drop-in library so any Nostr app can pair with a FIPS signer | Coming |

## Limits

- **One VPN at a time.** iOS runs one VPN at a time. While FIPS Node is on, another VPN can't be, and when FIPS Node is off, Meshign can't sign.
- **64 KB per request.** NIP-44 can encrypt up to 64 KB, so very large events can't be signed over the mesh. That includes follow lists of about 990+ people, big mute lists and long articles. Apps get an error instead of a signature.
- **Mesh only.** Meshign never contacts a Nostr relay. It has no push and no relay fallback, so if the mesh can't reach your phone, the request fails.
- **iPhone only.** The app targets iPhone. There's no iPad or Mac build yet.

## Security status

Meshign has **not** had a third-party security audit. It has had two internal security reviews (December 2026), and the signing code is open for anyone to read.

Those reviews found that the nsec doesn't leave the phone over the network. They also found some open items that are being fixed. The two most important are:

- **Deleting Meshign doesn't yet stop signing.** iOS keeps Keychain items after an app is deleted, and the FIPS Node tunnel can still read them. Until this is fixed, unpair your apps in Meshign *before* you delete it.
- **A stranger on the mesh can block new connections.** Someone with many throwaway nodes can fill the node's connection slots and keep your apps from reaching the signer. This is a denial of service, not a key leak. A first fix is in review, and the rest is in progress.

Until these are closed, try Meshign with a secondary key first.

Please report security issues privately, as described in [SECURITY.md](SECURITY.md), not in public issues.

## For developers

### Layout

| Path | What it holds |
|---|---|
| `Clave/` | The SwiftUI app: accounts, pairing, approvals, activity, settings. `Clave/Fips/` holds the FIPS Node bridge and pairing link. |
| `Packages/ClaveSignerKit` | The part the FIPS Node tunnel runs: `ClaveSignerHost`, the NIP-46 door (`FipsBunkerDoor`) and dispatch. `Sources/ClaveSignerKit/Shared/` links to `Shared/`, so the tunnel signs with the same code the app tests. |
| `Shared/` | Signing code shared by the app and the tunnel: `LightSigner` (NIP-46), `LightCrypto` and `NIP44v3*` (encryption), `ClientPermissions`, `SharedKV` (signer state in the Keychain), `FipsOutbox` |
| `ClaveNSE/` | Clave's notification extension. It isn't used for FIPS signing. |
| `relay-proxy/` | Clave's push proxy. Meshign doesn't use it. |
| `docs/FIPS_SIGNER.md` | How the signer runs inside the tunnel, the keys, the link and approvals |

The code keeps Clave's target, module and package names (`Clave`, `ClaveNSE`, `ClaveSignerKit`) so that changes can still be compared with and merged from upstream. Only the name users see is Meshign.

### IDs

| What | Value |
|---|---|
| App bundle ID | `dev.nostr.ClaveFIPS` |
| Notification extension | `dev.nostr.ClaveFIPS.ClaveNSE` |
| Tests | `dev.nostr.ClaveFIPSTests`, `dev.nostr.ClaveFIPSUITests` |
| Keychain group | `$(AppIdentifierPrefix)dev.nostr.clavefips.shared`, also carried by the FIPS Node tunnel |
| App Group | none: signer state is in the Keychain group |
| URL scheme | `clavefips://` |

Meshign and FIPS Node must be signed by the same team, because they share the Keychain group.

### Build

You need Xcode 26 with the iOS 26.4 SDK. The app runs on iOS 17.6 and later.

```bash
xcodebuild build -project Clave.xcodeproj -scheme Clave \
  -destination 'generic/platform=iOS Simulator'
```

Run the tests:

```bash
xcodebuild test -project Clave.xcodeproj -scheme Clave \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:ClaveTests
swift test --package-path Packages/ClaveSignerKit
```

To sign end to end you need the FIPS Node tunnel (fips-apple), which builds `ClaveSignerKit` from this repo. `docs/FIPS_SIGNER.md` describes a simulator setup that stands in for the tunnel.

Debug-only hooks (`Clave/Fips/FipsTestHooks.swift`): `CLAVE_TEST_NSEC`, `CLAVE_TEST_APPROVE_ALL=1` and `CLAVE_TEST_WIPE=1`.

## Credit and license

Meshign is a fork of **[Clave](https://github.com/DocNR/clave)** by **DocNR**: the iOS NIP-46 signer that wakes a notification extension with push to sign. Meshign's signer (`LightSigner`), its encryption (`LightCrypto`, NIP-44 v3), its permission model and most of its app come straight from Clave. Thank you, DocNR.

Meshign replaces Clave's relay and push path with the FIPS mesh. For relay-based signing, use Clave.

Clave's MIT license is kept unchanged in [LICENSE](LICENSE) (Copyright (c) 2026 DocNR), and it covers this fork.
