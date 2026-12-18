# Meshign

**A NIP-46 signer for iPhone that works only over the FIPS mesh. It uses no relays, no push servers and no relay fallback.**

> **Beta.** Meshign is in TestFlight and hasn't had an independent security audit yet. Try it with a secondary key. If you can audit it, see [Independent audits wanted](#independent-audits-wanted).

Meshign keeps your Nostr secret key (nsec) in the iPhone Keychain and signs for other Nostr apps. Requests come in over the FIPS mesh, not through a Nostr relay or a push proxy, so no relay or push server sits between the app that asks and the phone that signs. Mesh nodes on the route forward only encrypted packets.

Meshign is built on [Clave](https://github.com/DocNR/clave) by DocNR. See [Credit](#credit-and-license).

## How it works

```
Nostr app ── its FIPS node ── FIPS mesh ── your phone's FIPS node (FIPS Node app, VPN tunnel)
                                              └─ mesh TCP 4846 → Meshign's signer → reply
```

- **One FIPS Node per device, and Meshign is a client of it.** Meshign has no node of its own. The FIPS Node app runs the phone's one FIPS node in its VPN tunnel. Meshign's signer runs as a service on that node, on mesh port 4846, and the Meshign app is where you manage keys, pairings and approvals.
- **It signs while the phone is locked.** The tunnel keeps running when Meshign is closed and the screen is off, so trusted apps get their answers without you opening anything.
- **The nsec stays in the Keychain.** Your account keys are stored in a Keychain group that Meshign shares with the FIPS Node tunnel. They are readable after first unlock, on this device only, and are never synced to iCloud or put in backups. The keys are never sent over the mesh. Only NIP-44 ciphertext is.
- **The node has its own key.** The FIPS node's key belongs to FIPS Node, and Meshign never sees it. Meshign refuses to start if the node key is the same as one of your account keys.
- **You still approve what matters.** Each paired app gets a trust level (Full, Medium or Low) and per-kind rules. A request that needs your tap waits in Meshign's inbox. You approve it in the app, and the reply goes back over the mesh.
- **New pairings ask every time (next build).** From the next TestFlight build, an app that pairs starts at "ask every time": every request waits for your tap until you raise its trust in Meshign. In the current build, new pairings start at Medium.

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
| fips-signer-kit | A drop-in library so any Nostr app can pair with a FIPS signer | Coming |

## Limits

- **One VPN at a time.** iOS runs one VPN at a time. While FIPS Node is on, another VPN can't be, and when FIPS Node is off, Meshign can't sign.
- **About 40 KB per request.** A request has to fit in one mesh message once it is encrypted and wrapped, which leaves room for about 40 KB of event. Very large events can't be signed over the mesh. That includes follow lists of more than about 500 people, big mute lists and long articles. Apps get an error instead of a signature.
- **Mesh only.** Meshign never contacts a Nostr relay. It has no push and no relay fallback, so if the mesh can't reach your phone, the request fails.
- **iPhone only.** The app targets iPhone. There's no iPad or Mac build yet.

## Security status

Meshign has **not** had an independent security audit. It has had two internal reviews, both in December 2026: one before the public TestFlight, and a second one on the code in TestFlight 1.0 (7). The signing code is open for anyone to read.

Both reviews found that the nsec doesn't leave the phone over the network, that Meshign never talks to a Nostr relay, and that debug-only test hooks are left out of release builds.

### Fixed since the first review

- The Release build no longer shows sample mesh data. The mesh status is live.
- A one-time pairing secret really works once: it can't be used by two apps at the same moment, and it expires after 10 minutes.
- Scanning or pasting an app's link no longer pairs that app by itself. Nothing is granted until the app connects with the secret.
- Unpairing an app sticks. The tunnel can't write the old pairing back.
- Strangers on the mesh can't fill your activity log, and they get no signed reply.
- The signer gives the same answer whether or not an account is on this phone, so it's much harder to probe which accounts it holds.
- Meshign checks that the FIPS node status it reads is signed by the node, and remembers that node.
- A malformed encrypted message is rejected instead of being read past its end.
- Exporting a key needs a device passcode, and the copied link stays on this device.

### Still open

Fixes for the first three are in progress for the next build.

- **New pairings start at Medium.** Anyone who gets hold of a live pairing secret is paired at Medium with no tap on the phone, and the same-phone sign-in handoff can't check which app receives its link. From the next build, new pairings start at "ask every time".
- **The Connect screen's QR can show up in screenshots.** The app switcher preview and screen recordings can capture it while it's live.
- **Two rare timing gaps between the app and the tunnel.** Under heavy contention they can drop an approved reply or weaken the one-time secret check.
- **Medium auto-signs some sensitive lists.** These include your DM relay list, your mute list and relay sign-in events. Until the defaults change, use Low for apps you don't fully trust, or add these kinds under Settings › Protected Event Kinds.
- **Deleting Meshign doesn't stop signing.** iOS keeps Keychain items after an app is deleted, and the FIPS Node tunnel can still read them. Unpair your apps and delete your accounts in Meshign *before* you delete it.
- **A stranger on the mesh can block new connections.** This is a denial of service, not a key leak. Apps that are already connected keep working.
- **The remembered FIPS node can't be reset yet.** If the node's key changes, Meshign shows "This isn't your FIPS Node." until it is reinstalled. Nothing leaks.
- **A small timing difference** can still hint whether an account is on this phone.
- **Smaller hardening items:** what goes to the clipboard and logs, and leftover code from Clave that Meshign doesn't use.

Until these are closed, try Meshign with a secondary key first.

## Independent audits wanted

We'd like people outside this team to try to break Meshign. Please focus on:

- **Keys:** how the nsec is stored, shared with the FIPS Node tunnel, exported and deleted (`Shared/SharedKeychain.swift`, `Shared/SharedKV.swift`, `Clave/Views/Settings/ExportKeySheet.swift`).
- **Pairing:** the one-time secret, its expiry and lock, Scan/Paste, the `meshign://connect` handoff, trust levels and per-kind rules (`Shared/LightSigner.swift`, `Shared/SharedStorage.swift`, `Shared/ClientPermissions.swift`, `Clave/Views/Connect/`).
- **The door on mesh port 4846:** what a stranger on the mesh can do with it, from probing to flooding (`Packages/ClaveSignerKit/Sources/ClaveSignerKit/FipsBunkerDoor.swift`).
- **FIPS-only refusals:** any path that reaches a relay, a push server or the network outside the mesh (`Shared/FipsOnly.swift` and the paths it guards).
- **Encryption:** NIP-44 and NIP-04 as Meshign uses them (`Shared/LightCrypto.swift`, `Shared/NIP44v3*`).

The FIPS Node app, the FIPS mesh itself and iOS are out of scope here. Tell us anyway if you find something there, and we'll pass it on.

**How to report:** privately, as described in [SECURITY.md](SECURITY.md). Please don't open a public issue.

**What we'll do:** reply within 3 days, tell you how serious we think it is within 7 days, fix it, and credit you in the release notes unless you'd rather stay anonymous. We'll agree a disclosure date with you once the fix is out.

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
