# Security Policy

Meshign holds your Nostr secret key (nsec). A security issue here is especially serious, so please report it privately.

## Reporting a vulnerability

**Don't open a public GitHub issue for security problems.**

Contact the Meshign maintainer privately:

- **Nostr DM** (NIP-17 preferred): `<MESHIGN SECURITY NPUB: to be filled in by the maintainer>`

<!-- TODO(Logen): add the Meshign security contact above. This file used to list Clave upstream's npub and email; those reach Clave's maintainer, not Meshign's, so they were removed. GitHub private vulnerability reporting is off on this repo (checked 2026-12-18); turning it on would give a second private channel. -->

Please include:

- What the issue is and what it lets someone do
- Steps to reproduce, or a proof of concept
- The Meshign build number (Settings › About), the FIPS Node build, and your iOS version
- Whether you've told anyone else

Meshign is a fork of [Clave](https://github.com/DocNR/clave). If the issue is also in Clave's own code, tell us and we'll pass it on to Clave's maintainer, or report it to Clave as described in Clave's SECURITY.md.

## What we'll do

- Reply within 3 days.
- Tell you how serious we think it is within 7 days.
- Fix Critical and High issues in a build of their own. Medium issues go in the next build. Low issues are tracked in the open.
- Credit you in the release notes, unless you'd rather stay anonymous.

## Scope

**In scope:**

- The Meshign iOS app
- `Packages/ClaveSignerKit`: the signer and the NIP-46 door on mesh port 4846 that the FIPS Node tunnel runs
- Signing and crypto code in `Shared/`: NIP-46 (`LightSigner`), NIP-44 and NIP-04, BIP-340 Schnorr, HKDF, HMAC
- Key handling: Keychain attributes and the Keychain group shared with the FIPS Node tunnel, export, clipboard, app-switcher snapshots
- Pairing: the one-time secret, its expiry and lock, Scan/Paste, the `meshign://connect` handoff, trust levels and per-kind rules
- FIPS-only: any path that reaches a Nostr relay, a push server or the network outside the mesh

**Out of scope here** (tell us anyway, and we'll pass it on):

- The FIPS Node app and the FIPS mesh itself
- `relay-proxy/` and `ClaveNSE/`: Clave's push path, which Meshign doesn't use
- iOS kernel attacks, sandbox escapes or XNU bugs
- Apple's build chain, code signing or App Store review
- Hardware attacks (Secure Enclave bypass, JTAG, physical side channels)
- Jailbroken devices
- Social engineering outside the app
- Physical access to an unlocked device

## Testing

Test against your own phones and your own FIPS nodes. Don't run attacks against other people's nodes on the mesh, or against Clave's production servers.

## Disclosure

Once a fix has shipped and users have had a reasonable window to update, the issue can be made public, by a write-up in this repo or by you, whichever you prefer. We'll agree the date with you.

## Past reviews

Meshign has had two internal security reviews (December 2026) and no independent audit yet. The README's [Security status](README.md#security-status) lists what they found, what's fixed and what's still open. If you can audit Meshign, see [Independent audits wanted](README.md#independent-audits-wanted).
