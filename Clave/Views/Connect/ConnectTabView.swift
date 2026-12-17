import SwiftUI

/// Root of the Connect tab: FIPS sign-in only.
///
/// Meshign pairs one way: it shows a `bunker://…?fips=` link that names this
/// phone's FIPS node and the signer's mesh port (4846), never a relay. The
/// other app pastes or scans it and reaches the signer over the FIPS mesh.
/// There is no nostrconnect scanner or paste field: nostrconnect links name
/// relays, and Meshign refuses them.
struct ConnectTabView: View {

    @Environment(AppState.self) private var appState

    /// The account the link signs for: the current account, else the first.
    private var signerPubkey: String? {
        appState.currentAccount?.pubkeyHex ?? appState.accounts.first?.pubkeyHex
    }

    var body: some View {
        NavigationStack {
            Group {
                if let signerPubkey {
                    // Re-seed the view when the current account changes.
                    BunkerURIRender(signerPubkey: signerPubkey)
                        .id(signerPubkey)
                } else {
                    noKeyState
                }
            }
            .navigationTitle("Sign in with FIPS")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var noKeyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "key.slash")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("No key yet")
                .font(.headline)
            Text("Add a Nostr key in Settings to get a FIPS sign-in link.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
