import SwiftUI

/// The FIPS sign-in link (QR + text card + action buttons) for one signer
/// account: `bunker://<signer>?fips=<node npub>&fips_port=4846&secret=<s>`.
/// It names this phone's FIPS node, never a relay. Binds to an explicit
/// `signerPubkey`, so a different account's link can be shown without
/// switching the active account.
///
/// The root of the Connect tab. The "Sharing as @…" header re-presents the
/// single-mode picker, so multi-account users can switch in place. Until
/// FIPS Node runs there is no node npub and so no link; the view says why.
struct BunkerURIRender: View {

    @Environment(AppState.self) private var appState

    /// The account whose bunker URI is rendered. Seeded from the caller's
    /// pick but held as local state so the header's account switcher can
    /// retarget the view without involving the parent's navigation state.
    @State private var signerPubkey: String

    @State private var showQR = false
    @State private var copiedBunker = false
    @State private var showCapAlert = false
    @State private var showAccountPicker = false
    @State private var showHelp = false
    @State private var node = FipsSignerNode.shared

    init(signerPubkey: String) {
        _signerPubkey = State(initialValue: signerPubkey)
    }

    // MARK: - Computed

    private var bunkerURI: String {
        // `bunkerSecretsTick` observation forces re-evaluation after rotation.
        let _ = appState.bunkerSecretsTick
        return appState.bunkerURI(for: signerPubkey) ?? ""
    }

    /// Live paired-client count for the selected signer. Mirrors the
    /// same pattern as `ConnectBunkerTabView.isAtPairingCap` but scoped to
    /// the explicit signer rather than `currentAccount`.
    private var isAtPairingCap: Bool {
        let _ = appState.bunkerSecretsTick
        return SharedStorage.getConnectedClients(for: signerPubkey).count >= Account.maxClientsPerAccount
    }

    // MARK: - Body

    var body: some View {
        let _ = appState.bunkerSecretsTick
        Group {
            if bunkerURI.isEmpty {
                ScrollView {
                    VStack(spacing: 16) {
                        accountHeader
                        nodeOffCard
                        helpLink
                    }
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        accountHeader
                        qrCard
                        uriCard
                        actionRow
                        fipsNote
                        helpLink
                    }
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
        }
        .task {
            // Keep the node status (and so the link) fresh while shown.
            await node.start()
            #if DEBUG
            if ProcessInfo.processInfo.environment["MESHIGN_STILL"] == "connect-help" { showHelp = true }
            #endif
        }
        .sheet(isPresented: $showHelp) {
            ConnectHelpSheet()
        }
        .sheet(isPresented: $showQR) {
            QRCodeView(content: bunkerURI)
        }
        .sheet(isPresented: $showAccountPicker) {
            ConnectAccountPicker(mode: .single, parsedURI: nil) { pubkeys in
                showAccountPicker = false
                if let picked = pubkeys.first, picked != signerPubkey {
                    signerPubkey = picked
                    // Drop the transient "Copied" confirmation — it
                    // referred to the previous account's link.
                    copiedBunker = false
                }
            }
        }
        .alert("Connection limit reached", isPresented: $showCapAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("You've reached the \(Account.maxClientsPerAccount)-client cap on this account. Unpair a client in Settings → Clients to pair a new one.")
        }
    }

    // MARK: - Subviews

    /// Visual reminder of which account this sign-in link signs for. Helps
    /// when the user navigates here from the picker — the link itself is
    /// opaque hex, so a labelled avatar makes the binding obvious.
    ///
    /// When more than one account exists the card doubles as the account
    /// switcher: tapping re-presents the single-mode picker and rebinds
    /// the whole view to the picked signer. Single-account users get the
    /// same card as static context (nothing to switch to).
    @ViewBuilder
    private var accountHeader: some View {
        if let account = appState.accounts.first(where: { $0.pubkeyHex == signerPubkey }) {
            let canSwitch = appState.accounts.count > 1
            Button {
                showAccountPicker = true
            } label: {
                HStack(spacing: 14) {
                    accountAvatar(for: account, size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Sharing as @\(account.displayLabel)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(truncatedNpub(account.pubkeyHex))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if canSwitch {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            // Not .disabled: that greys out a single account's header.
            .allowsHitTesting(canSwitch)
            .accessibilityHint(canSwitch ? "Switches the account this sign-in link is for" : "")
        }
    }

    /// Account avatar reading the on-disk profile-picture cache
    /// (`cached-profile-<pubkey>.dat` in the app group). Falls back to
    /// gradient+initials when no cached image exists. Matches the pattern
    /// used in `AccountStripView`, `SettingsView`, and `SlimIdentityBar` —
    /// fixes the previous `AsyncImage(url:)` cache-miss flicker that
    /// rendered "default" on every sheet presentation.
    private func accountAvatar(for account: Account, size: CGFloat) -> some View {
        CachedAccountAvatarView(pubkeyHex: account.pubkeyHex,
                                displayLabel: account.displayLabel,
                                size: size)
    }

    /// Bech32-encoded npub for the account, truncated for compact display.
    /// Same shape as `ConnectAccountPicker.truncatedNpub`.
    private func truncatedNpub(_ pubkeyHex: String) -> String {
        guard let npub = try? Nip19.encodeNpub(pubkeyHex: pubkeyHex),
              npub.count > 16 else {
            return String(pubkeyHex.prefix(12)) + "…"
        }
        return "\(npub.prefix(12))…\(npub.suffix(4))"
    }

    private var qrCard: some View {
        VStack(spacing: 8) {
            Button {
                showQR = true
            } label: {
                QRCodeView.makeImage(for: bunkerURI)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: 240)
            }
            .buttonStyle(.plain)
            Text("Scan the code, or **Copy** the link into the other app")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var uriCard: some View {
        Button {
            copyBunkerURI()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("FIPS sign-in link")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(bunkerURI)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    // Whole link, so fips= and the absence of a relay show.
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var actionRow: some View {
        let theme = AccountTheme.forAccount(pubkeyHex: signerPubkey)
        return HStack(spacing: 8) {
            Button {
                copyBunkerURI()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: copiedBunker ? "checkmark" : "doc.on.doc")
                    Text(copiedBunker ? "Copied" : "Copy link")
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(copiedBunker ? .green : theme.accent)

            Button {
                if isAtPairingCap {
                    showCapAlert = true
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                } else {
                    appState.rotateBunkerSecret(for: signerPubkey)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                    Text("New secret")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    /// Shown instead of the link until FIPS Node runs: the link needs the
    /// node's npub, and the signer answers inside FIPS Node's tunnel.
    private var nodeOffCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("Turn on FIPS Node")
                .font(.headline)
            Text(nodeOffReason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("Your sign-in link shows here once it's on.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private var nodeOffReason: String {
        if case .failed(let why) = node.state { return why }
        return "Meshign signs inside the FIPS Node app. Checking for it…"
    }

    /// What the link is and what the other app needs. Plain facts, no relay.
    private var fipsNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.teal)
                .accessibilityHidden(true)
            Text("The link names this phone's FIPS node, not a relay. The other app needs FIPS on its device. The secret works once, then changes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private var helpLink: some View {
        Button {
            showHelp = true
        } label: {
            Label("How FIPS sign-in works", systemImage: "info.circle")
                .font(.footnote.weight(.medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .padding(.top, 2)
    }

    // MARK: - Actions

    private func copyBunkerURI() {
        UIPasteboard.general.setItems(
            [["public.utf8-plain-text": bunkerURI]],
            options: [.expirationDate: Date().addingTimeInterval(120)]
        )
        copiedBunker = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedBunker = false }
    }
}
