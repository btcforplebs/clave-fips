import SwiftUI
import AVFoundation

/// Root of the Connect tab (Night Vault): "Sign in elsewhere".
///
/// Show QR is the main option: Meshign's FIPS sign-in link
/// (`bunker://<signer>?fips=<node npub>&fips_port=4846&secret=<s>`) as a big
/// QR on a silver plate, for Nostr Vault on another device to scan. Scan and
/// Paste read a code from the other side; Meshign is FIPS-only, so they only
/// say what a code is and steer relay codes (nostrconnect, relay bunker
/// links) back to Show QR. The signer itself is unchanged.
struct ConnectTabView: View {

    enum Mode: String, CaseIterable, Identifiable {
        case show = "Show QR", scan = "Scan", paste = "Paste"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .show: "qrcode"
            case .scan: "qrcode.viewfinder"
            case .paste: "doc.on.clipboard"
            }
        }
    }

    @Environment(AppState.self) private var appState
    @State private var mode: Mode = .show
    @State private var pickedSigner: String?
    @State private var node = FipsSignerNode.shared
    @State private var copied = false
    @State private var showCapAlert = false
    @State private var showAccountPicker = false
    @State private var showHelp = false
    @State private var showFullQR = false

    /// The account the link signs for: picked, else current, else first.
    private var signerPubkey: String? {
        pickedSigner ?? appState.currentAccount?.pubkeyHex ?? appState.accounts.first?.pubkeyHex
    }

    private var account: Account? {
        appState.accounts.first { $0.pubkeyHex == signerPubkey }
    }

    private var link: String {
        let _ = appState.bunkerSecretsTick
        guard let signerPubkey else { return "" }
        return appState.bunkerURI(for: signerPubkey) ?? ""
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NightTopline {
                        Button { showHelp = true } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(NV.silver.opacity(0.7))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("How FIPS sign-in works")
                    }
                    .padding(.top, 8)

                    MetalTitle("Sign in elsewhere")
                        .padding(.top, 14)
                    subtitle
                        .padding(.top, 8)

                    modePicker
                        .padding(.top, 18)

                    Group {
                        switch mode {
                        case .show: showPane
                        case .scan: ConnectReadPane(source: .scan) { mode = .show }
                        case .paste: ConnectReadPane(source: .paste) { mode = .show }
                        }
                    }
                    .padding(.top, 22)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .nightPage()
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await node.start()
                #if DEBUG
                switch ProcessInfo.processInfo.environment["MESHIGN_STILL"] {
                case "connect-help": showHelp = true
                case "connect-scan": mode = .scan
                case "connect-paste": mode = .paste
                default: break
                }
                #endif
            }
            .sheet(isPresented: $showHelp) { ConnectHelpSheet() }
            .sheet(isPresented: $showFullQR) { QRCodeView(content: link) }
            .sheet(isPresented: $showAccountPicker) {
                ConnectAccountPicker(mode: .single, parsedURI: nil) { pubkeys in
                    showAccountPicker = false
                    if let picked = pubkeys.first { pickedSigner = picked; copied = false }
                }
            }
            .alert("Connection limit reached", isPresented: $showCapAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("You've reached the \(Account.maxClientsPerAccount)-app cap on this account. Unpair an app in Settings › Paired apps to pair a new one.")
            }
        }
    }

    // MARK: - Header

    @ViewBuilder
    private var subtitle: some View {
        if let account {
            let canSwitch = appState.accounts.count > 1
            Button {
                showAccountPicker = true
            } label: {
                (Text("Let Nostr Vault on another device sign as ")
                 + Text(account.displayLabel).foregroundStyle(canSwitch ? NV.periwinkle : NV.muted)
                 + Text(canSwitch ? " ▾" : "."))
                    .font(.system(size: 15))
                    .foregroundStyle(NV.muted)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .allowsHitTesting(canSwitch)
            .accessibilityHint(canSwitch ? "Switches the account this link signs for" : "")
        } else {
            Text("Add a Nostr key in Settings to get a FIPS sign-in link.")
                .font(.system(size: 15))
                .foregroundStyle(NV.muted)
        }
    }

    /// Show QR · Scan · Paste, the active one on a silver key.
    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases) { m in
                let on = m == mode
                Button {
                    withAnimation(.snappy(duration: 0.22)) { mode = m }
                } label: {
                    Label(m.rawValue, systemImage: m.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(on ? NV.night : NV.muted)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(hex: 0xF4F6FF), Color(hex: 0xC9CFEE)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .shadow(color: NV.periwinkle.opacity(0.35), radius: 7, y: 4)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(NV.hairline, lineWidth: 1))
    }

    // MARK: - Show QR

    @ViewBuilder
    private var showPane: some View {
        if account == nil {
            EmptyView()
        } else if link.isEmpty {
            nodeOff
        } else {
            VStack(spacing: 0) {
                qrPlate
                VStack(spacing: 4) {
                    Text(shortLink)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(NV.silver)
                    Text("One-time link · over FIPS only")
                        .font(.system(size: 12.5))
                        .foregroundStyle(NV.muted)
                }
                .multilineTextAlignment(.center)
                .padding(.top, 16)

                HStack(spacing: 12) {
                    Button(action: copyLink) {
                        Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(NightOutlineButtonStyle())
                    ShareLink(item: link) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(NightOutlineButtonStyle())
                }
                .padding(.top, 16)

                Button(action: newSecret) {
                    Label("New link", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NV.periwinkle)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityHint("Makes a new secret. Apps already paired keep working.")
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// The QR on a silver plate, Meshign's mark in the middle.
    private var qrPlate: some View {
        Button { showFullQR = true } label: {
            ZStack {
                NightQR.image(for: link)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                Image("ClaveLogo")
                    .resizable()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white, lineWidth: 4))
            }
            .padding(18)
            .background(Color(hex: 0xF1F3FF), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(18)
            .background(NV.plate, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous).stroke(.white.opacity(0.4), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: 26, y: 22)
            .frame(maxWidth: 300)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("FIPS sign-in QR code")
        .accessibilityHint("Shows the code full screen")
    }

    private var shortLink: String {
        guard let signerPubkey else { return "" }
        return "bunker://\(signerPubkey.prefix(4))…\(signerPubkey.suffix(4)) · fips · \(FipsPairing.signerPort)"
    }

    private var nodeOff: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(NV.amber)
                .accessibilityHidden(true)
            Text("Turn on FIPS Node")
                .font(.headline)
                .foregroundStyle(NV.silver)
            Text(nodeOffReason)
                .font(.subheadline)
                .foregroundStyle(NV.muted)
            Text("Your sign-in code shows here once it's on.")
                .font(.footnote)
                .foregroundStyle(NV.faint)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(NV.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var nodeOffReason: String {
        if case .failed(let why) = node.state { return why }
        return "Meshign signs inside the FIPS Node app. Checking for it…"
    }

    // MARK: - Actions

    private func copyLink() {
        UIPasteboard.general.setItems([["public.utf8-plain-text": link]],
                                      options: [.expirationDate: Date().addingTimeInterval(120)])
        copied = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }

    private func newSecret() {
        guard let signerPubkey else { return }
        if SharedStorage.getConnectedClients(for: signerPubkey).count >= Account.maxClientsPerAccount {
            showCapAlert = true
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        } else {
            appState.rotateBunkerSecret(for: signerPubkey)
            copied = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }
}

// MARK: - Scan / Paste

/// What a scanned or pasted code is, as far as a FIPS-only signer cares.
enum ConnectCode: Equatable {
    case nostrconnect      // pairs through relays: refused
    case relayBunker       // bunker link naming a relay: refused
    case fipsSignerLink    // another signer's FIPS link: belongs in a client
    case unknown

    init(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("nostrconnect://") { self = .nostrconnect }
        else if s.hasPrefix("bunker://") {
            let q = URLComponents(string: s)?.queryItems ?? []
            self = q.contains { $0.name == "fips" } ? .fipsSignerLink : .relayBunker
        } else { self = .unknown }
    }

    var title: String {
        switch self {
        case .nostrconnect: "That's a nostrconnect code"
        case .relayBunker: "That's a relay sign-in link"
        case .fipsSignerLink: "That's a signer's FIPS link"
        case .unknown: "Not a sign-in code"
        }
    }

    var message: String {
        switch self {
        case .nostrconnect, .relayBunker:
            "It goes through relays, and Meshign signs over FIPS only. In Nostr Vault, pick FIPS sign-in and scan Meshign's code from Show QR."
        case .fipsSignerLink:
            "It's for a Nostr app to sign in with, not for Meshign. To sign in with Meshign, scan Meshign's code from Show QR."
        case .unknown:
            "Meshign reads Nostr sign-in codes. To sign in elsewhere, show Meshign's code from Show QR."
        }
    }
}

struct ConnectReadPane: View {
    enum Source { case scan, paste }
    let source: Source
    let onShowQR: () -> Void

    @Environment(AppState.self) private var appState
    @State private var result: ConnectCode?
    @State private var cameraState: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch source {
            case .scan: scanner
            case .paste: paster
            }
            if let result { resultCard(result) }
            Text("Meshign signs over FIPS only. Codes that go through relays are refused.")
                .font(.footnote)
                .foregroundStyle(NV.muted)
        }
        .onAppear {
            #if DEBUG
            if let demo = ProcessInfo.processInfo.environment["MESHIGN_DEMO_CODE"] {
                text = demo; result = ConnectCode(demo)
            }
            #endif
        }
    }

    @ViewBuilder
    private var scanner: some View {
        Group {
            switch cameraState {
            case .authorized:
                QRScannerView(isScanning: result == nil && appState.selectedTab == .connect,
                              onCode: { read($0) },
                              onPermissionDenied: { cameraState = .denied })
            case .notDetermined:
                ProgressView().tint(NV.silver)
                    .task {
                        let ok = await AVCaptureDevice.requestAccess(for: .video)
                        cameraState = ok ? .authorized : .denied
                    }
            default:
                VStack(spacing: 12) {
                    Image(systemName: "camera.fill").font(.system(size: 32)).foregroundStyle(NV.faint)
                    Text("Camera access is off").font(.headline).foregroundStyle(NV.silver)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(NightOutlineButtonStyle())
                    .frame(maxWidth: 200)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(NV.plateEdge, lineWidth: 1))
        .overlay(alignment: .bottom) {
            if result != nil {
                Button("Scan again") { result = nil }
                    .buttonStyle(NightOutlineButtonStyle())
                    .frame(maxWidth: 180)
                    .padding(.bottom, 16)
            }
        }
    }

    private var paster: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                if let s = UIPasteboard.general.string { text = s; read(s) }
            } label: {
                Label("Paste from clipboard", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(NightOutlineButtonStyle())
            TextField("", text: $text, prompt: Text("bunker://… or nostrconnect://…").foregroundStyle(NV.faint))
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(NV.silver)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { read(text) }
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(NV.hairline, lineWidth: 1))
        }
    }

    private func resultCard(_ code: ConnectCode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(code.title, systemImage: code == .unknown ? "questionmark.circle" : "nosign")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NV.amber)
            Text(code.message)
                .font(.subheadline)
                .foregroundStyle(NV.silver.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Button("Show Meshign's QR", action: onShowQR)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NV.periwinkle)
                .frame(minHeight: 44)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NV.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(NV.amber.opacity(0.3), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func read(_ raw: String) {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let code = ConnectCode(raw)
        UINotificationFeedbackGenerator().notificationOccurred(code == .unknown ? .error : .warning)
        withAnimation { result = code }
    }
}
