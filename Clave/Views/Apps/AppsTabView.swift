import SwiftUI

private enum AppsNavTarget: Hashable {
    case app(pubkey: String)
}

private enum AppsAnchor: Hashable {
    case explore
}

/// The Apps tab (Night Vault): the apps connected to Meshign on top (tap one
/// to see and change what it may sign), then FIPS apps to try.
struct AppsTabView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var apps: [AppsModel.ConnectedApp] = []
    @State private var repairOffers: [SharedStorage.RepairOffer] = []
    @State private var path = NavigationPath()
    @State private var node = FipsSignerNode.shared
    @State private var didRunStillHook = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        NightTopline().padding(.top, 8)
                        MetalTitle("Apps").padding(.top, 14)
                        ForEach(repairOffers) { offer in
                            RepairOfferCard(offer: offer) { refresh() }
                                .padding(.top, 18)
                        }
                        connectedSection.padding(.top, 22)
                        exploreSection
                            .padding(.top, 34)
                            .id(AppsAnchor.explore)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
                // Keep the last card clear of the floating tab bar: a page
                // shorter than the screen doesn't pick up the bar's inset.
                .contentMargins(.bottom, 88, for: .scrollContent)
                .onAppear {
                    refresh()
                    runStillHook(proxy)
                }
            }
            .nightPage()
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: appState.currentAccount?.pubkeyHex) { _, _ in refresh() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
            .onReceive(NotificationCenter.default.publisher(for: .signingCompleted)) { _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .signerStorageChanged)) { _ in refresh() }
            .navigationDestination(for: AppsNavTarget.self) { target in
                switch target {
                case .app(let pubkey):
                    ClientDetailView(pubkey: pubkey)
                        .scrollContentBackground(.hidden)
                        .background(NightBackdrop())
                        // Back from a rename or unpair: show it in the list.
                        .onDisappear { refresh() }
                }
            }
        }
    }

    // MARK: - Connected

    private var connectedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("Connected to Meshign")
                Spacer()
                if !apps.isEmpty {
                    Text("\(apps.count)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NV.muted)
                        .accessibilityLabel("\(apps.count) \(apps.count == 1 ? "app" : "apps")")
                }
            }
            if apps.isEmpty {
                emptyConnected
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                        if i > 0 { Hairline().padding(.leading, 58) }
                        NavigationLink(value: AppsNavTarget.app(pubkey: app.pubkey)) {
                            appRow(app)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("apps-row-\(i)")
                        .accessibilityHint("Shows what this app may sign")
                    }
                }
                .padding(.horizontal, 14)
                .background(NV.night.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(NV.hairline, lineWidth: 1))
            }
        }
    }

    private var emptyConnected: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("No apps connected yet. Pair one from **Connect**, and you can set what it may sign here.")
                .font(.subheadline)
                .foregroundStyle(NV.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                appState.selectedTab = .connect
            } label: {
                Label("Connect an app", systemImage: "qrcode")
            }
            .buttonStyle(NightOutlineButtonStyle())
            .accessibilityIdentifier("apps-connect")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NV.night.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(NV.hairline, lineWidth: 1))
    }

    private func appRow(_ app: AppsModel.ConnectedApp) -> some View {
        HStack(spacing: 14) {
            appAvatar(app)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NV.silver)
                    .lineLimit(1)
                Text(AppsModel.trustSummary(app.trust))
                    .font(.system(size: 13))
                    .foregroundStyle(NV.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(MeshFormat.ago(Date(timeIntervalSince1970: app.lastSeen)))
                .font(.system(size: 12))
                .foregroundStyle(NV.faint)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("used \(MeshFormat.ago(Date(timeIntervalSince1970: app.lastSeen)))")
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NV.faint)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 13)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func appAvatar(_ app: AppsModel.ConnectedApp) -> some View {
        Group {
            if let url = FipsOnly.remoteImageURL(app.imageURL) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        AvatarView(pubkeyHex: app.pubkey, name: app.name, size: 44)
                    }
                }
            } else {
                AvatarView(pubkeyHex: app.pubkey, name: app.name, size: 44)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityHidden(true)
    }

    // MARK: - Explore

    private var exploreSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Explore FIPS apps")
            ForEach(AppsModel.explore) { app in
                exploreCard(app)
            }
        }
    }

    private func exploreCard(_ app: AppsModel.FipsApp) -> some View {
        let running = app.id == "fips-node" && node.state == .running
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: app.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(NV.ink)
                    .frame(width: 44, height: 44)
                    .background(NV.plate, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(app.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(NV.silver)
                        if running { GlowPill(text: "Running") }
                    }
                    Text(app.line)
                        .font(.system(size: 13))
                        .foregroundStyle(NV.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                openURL(app.url)
            } label: {
                Label(app.linkTitle, systemImage: "arrow.down.app")
            }
            .buttonStyle(NightOutlineButtonStyle())
            .accessibilityHint("Opens \(app.name) in TestFlight")
            .accessibilityIdentifier("apps-get-\(app.id)")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NV.night.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(NV.hairline, lineWidth: 1))
    }

    // MARK: - Data

    private func refresh() {
        apps = AppsModel.connectedApps(SharedStorage.getClientPermissions(), signer: appState.signerPubkeyHex)
        repairOffers = SharedStorage.repairOffers(for: appState.signerPubkeyHex)
    }

    // MARK: - Simulator stills (DEBUG)

    /// `MESHIGN_STILL=apps|apps-perms|apps-explore`. With `MESHIGN_SEED_APPS=1`
    /// three sample apps are saved for the current key first (`MESHIGN_SEED_REPAIR=1`
    /// adds a re-pair offer; simulator only:
    /// erase the sim before running tests).
    private func runStillHook(_ proxy: ScrollViewProxy) {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard !didRunStillHook, let still = env["MESHIGN_STILL"], still.hasPrefix("apps") else { return }
        didRunStillHook = true
        Task { @MainActor in
            if env["MESHIGN_SEED_APPS"] == "1" {
                for _ in 0..<20 where appState.signerPubkeyHex.isEmpty {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                seedSampleApps()
                refresh()
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            switch still {
            case "apps-perms":
                if let first = apps.first { path.append(AppsNavTarget.app(pubkey: first.pubkey)) }
            case "apps-explore":
                withAnimation { proxy.scrollTo(AppsAnchor.explore, anchor: .bottom) }
            default: break
            }
        }
        #endif
    }

    #if DEBUG
    private func seedSampleApps() {
        let signer = appState.signerPubkeyHex
        guard !signer.isEmpty, SharedStorage.getClientPermissions(forSigner: signer).isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let samples: [(String, String, TrustLevel, Double, Int)] = [
            ("5c8a1f0e9b2d47a3c6e1f08d93b7a2e4c5d6f7081a2b3c4d5e6f708192a3b4c5", "Nostr Vault", .medium, 180, 412),
            ("a3e9d1c27b4f5068e1d2c3b4a5968778695a4b3c2d1e0f1a2b3c4d5e6f7a8b9c", "Coracle", .low, 7200, 87),
            ("0f1e2d3c4b5a69788796a5b4c3d2e1f00112233445566778899aabbccddeeff0", "Zap.stream", .full, 93600, 9),
        ]
        for (pubkey, name, trust, ago, count) in samples {
            SharedStorage.saveClientPermissions(ClientPermissions(
                pubkey: pubkey, trustLevel: trust, kindOverrides: [:],
                methodPermissions: ClientPermissions.defaultMethodPermissions,
                name: name, connectedAt: now - ago - 86400, lastSeen: now - ago,
                requestCount: count, signerPubkeyHex: signer))
        }
        // `MESHIGN_SEED_REPAIR=1`: Nostr Vault signs in again with a new key.
        if ProcessInfo.processInfo.environment["MESHIGN_SEED_REPAIR"] == "1" {
            let newKey = String(repeating: "7e", count: 32)
            SharedStorage.saveClientPermissions(ClientPermissions(
                pubkey: newKey, trustLevel: ClientPermissions.secretPairingTrust, kindOverrides: [:],
                methodPermissions: [], name: "Nostr Vault", connectedAt: now, lastSeen: now,
                requestCount: 0, signerPubkeyHex: signer))
            SharedStorage.addRepairOffer(.init(signer: signer, newClient: newKey,
                                               oldClient: samples[0].0, createdAt: now))
        }
    }
    #endif
}
