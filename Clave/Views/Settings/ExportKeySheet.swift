import SwiftUI
import LocalAuthentication

struct ExportKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var nsec: String?
    @State private var authError = ""
    @State private var copied = false

    /// Task 6: load nsec for the current account. Reads
    /// `currentSignerPubkeyHexKey` from UserDefaults (kept in sync by
    /// AppState). Stage C (account picker UX) will refactor this sheet
    /// to take a `pubkey: String` parameter so per-account export from
    /// AccountDetailView works.
    private static func loadCurrentNsec() -> String? {
        let pubkey = SharedConstants.sharedDefaults.string(forKey: SharedConstants.currentSignerPubkeyHexKey) ?? ""
        guard !pubkey.isEmpty else { return nil }
        return SharedKeychain.loadNsec(for: pubkey)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow("Export key")
                    .padding(.top, 8)

                if let nsec {
                    MetalTitle("Your secret key")
                        .padding(.top, 10)
                    GlowPill(text: "Never share this", color: NV.amber)
                        .padding(.top, 14)
                    Text("Anyone with this key can sign as you. Keep it somewhere only you can open.")
                        .font(.system(size: 15))
                        .foregroundStyle(NV.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)

                    Text(nsec)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(NV.silver)
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(NV.ink.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(NV.amber.opacity(0.45), lineWidth: 1))
                        .padding(.top, 22)

                    Button {
                        // Local-only + 120s expiration: avoid Universal Clipboard syncing
                        // the nsec to other Apple devices, and auto-clear after 2 minutes so
                        // it doesn't sit in the pasteboard indefinitely (audit finding A10.2).
                        UIPasteboard.general.setItems(
                            [["public.utf8-plain-text": nsec]],
                            options: [
                                .localOnly: true,
                                .expirationDate: Date().addingTimeInterval(120)
                            ]
                        )
                        copied = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    } label: {
                        Label(copied ? "Copied" : "Copy to Clipboard", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(NV.ink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(copied ? NV.mint : NV.amber, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 18)

                    Text("Copied keys clear from the clipboard after 2 minutes and don't go to your other devices.")
                        .font(.system(size: 13))
                        .foregroundStyle(NV.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                } else if !authError.isEmpty {
                    MetalTitle("Locked")
                        .padding(.top, 10)
                    Text(authError)
                        .font(.system(size: 15))
                        .foregroundStyle(NV.muted)
                        .padding(.top, 12)
                    Button("Try Again") { authenticate() }
                        .buttonStyle(NightOutlineButtonStyle())
                        .padding(.top, 22)
                } else {
                    MetalTitle("Unlocking…")
                        .padding(.top, 10)
                    HStack(spacing: 10) {
                        ProgressView().tint(NV.periwinkle)
                        Text("Confirm it's you to see the key.")
                            .font(.system(size: 15))
                            .foregroundStyle(NV.muted)
                    }
                    .padding(.top, 14)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(NightBackdrop())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(NV.periwinkle)
                }
            }
            .onAppear { authenticate() }
        }
        .preferredColorScheme(.dark)
        .snapshotProtected()
    }

    private func authenticate() {
        let context = LAContext()
        var error: NSError?

        // Try biometrics first, fall back to device passcode
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        // Delay to avoid crashing during sheet presentation animation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if context.canEvaluatePolicy(policy, error: nil) {
                context.evaluatePolicy(
                    policy,
                    localizedReason: "Authenticate to view your secret key"
                ) { success, authenticationError in
                    DispatchQueue.main.async {
                        if success {
                            nsec = ExportKeySheet.loadCurrentNsec()
                        } else {
                            authError = authenticationError?.localizedDescription ?? "Authentication failed"
                        }
                    }
                }
            } else {
                // No authentication available at all — show key directly
                nsec = ExportKeySheet.loadCurrentNsec()
            }
        }
    }
}
