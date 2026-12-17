import SwiftUI

// MARK: - FIPS node screen

/// Everything about this phone's FIPS node: is it up, its node key, its
/// peers right now, and the relays it finds them on.
struct MeshNodeView: View {
    @State private var store = FipsMeshStore.shared

    var body: some View {
        let s = store.status
        ScrollViewReader { proxy in
        Form {
            Section {
                MeshHero(status: s)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
            }

            if s.reachability != .unreachable {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        NodeKeyBadge()
                        CopyableKey(npub: s.nodeNpub)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Node key")
                } footer: {
                    Text("Identifies this phone on the FIPS mesh. It is not your Nostr address: don't give it out as your npub. Your Nostr keys are under Settings › Your Nostr keys, and never reach the node.")
                }
            }

            if s.reachability == .running {
                Section("This node") {
                    LabeledContent("Mesh address") {
                        Text(s.meshAddress)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Up for", value: MeshFormat.duration(s.uptime))
                    LabeledContent("Largest packet", value: "\(s.mtu) bytes")
                }

                Section {
                    ForEach(s.sortedPeers) { peer in
                        NavigationLink(value: MeshNavTarget.peer(npub: peer.npub)) {
                            MeshPeerRow(peer: peer)
                        }
                    }
                } header: {
                    Text("Peers · \(s.linkedCount) linked of \(s.peers.count)")
                } footer: {
                    Text("The node picks peers on its own and swaps them as links come and go. None are pinned.")
                }

                Section {
                    ForEach(s.peersPerRelay, id: \.relay) { item in
                        HStack {
                            Image(systemName: "dot.radiowaves.up.forward")
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                            Text(MeshFormat.relayHost(item.relay))
                                .font(.subheadline)
                            Spacer()
                            Text(item.count == 0 ? "no peers now" : "\(item.count) peer\(item.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Discovery relays").id("relays")
                } footer: {
                    Text("Nostr relays the node reads mesh adverts (kind 37195) from. A peer can be found on more than one.")
                }
            }

            Section { MeshPreviewBanner() }
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["MESHIGN_STILL"] == "node-relays" {
                Task { try? await Task.sleep(nanoseconds: 800_000_000); proxy.scrollTo("relays", anchor: .top) }
            }
            #endif
        }
        }
        .navigationTitle("FIPS node")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refresh() }
        .onAppear { store.startPolling() }
    }
}

/// Big status block at the top of the node screen.
struct MeshHero: View {
    let status: FipsMeshStatus

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(tint.opacity(0.15)).frame(width: 76, height: 76)
                Image(systemName: symbol)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title).font(.title3.weight(.bold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch status.reachability {
        case .running: status.linkedCount > 0 ? .teal : .orange
        case .stopped: .orange
        case .unreachable: .secondary
        }
    }

    private var symbol: String {
        switch status.reachability {
        case .running: "point.3.filled.connected.trianglepath.dotted"
        case .stopped: "pause.circle"
        case .unreachable: "bolt.horizontal.circle"
        }
    }

    private var title: String {
        switch status.reachability {
        case .running: status.linkedCount > 0 ? "On the mesh" : "Looking for peers"
        case .stopped: "FIPS Node is off"
        case .unreachable: "FIPS Node not found"
        }
    }

    private var subtitle: String {
        switch status.reachability {
        case .running:
            "\(status.linkedCount) peer\(status.linkedCount == 1 ? "" : "s") linked · up \(MeshFormat.duration(status.uptime))"
        case .stopped:
            "Turn it on in the FIPS Node app. Paired apps can't reach Meshign until it runs."
        case .unreachable:
            "Install FIPS Node and turn it on. Meshign signs through its mesh."
        }
    }
}

// MARK: - All peers

struct MeshPeersView: View {
    @State private var store = FipsMeshStore.shared

    var body: some View {
        let s = store.status
        List {
            Section {
                ForEach(s.sortedPeers) { peer in
                    NavigationLink(value: MeshNavTarget.peer(npub: peer.npub)) {
                        MeshPeerRow(peer: peer)
                    }
                }
            } footer: {
                Text("The node picks peers on its own and swaps them as links come and go. None are pinned.")
            }
        }
        .navigationTitle("Mesh peers")
        .onAppear { store.startPolling() }
    }
}

// MARK: - One peer

struct MeshPeerDetailView: View {
    let npub: String
    @State private var store = FipsMeshStore.shared

    var body: some View {
        Form {
            if let peer = store.status.peers.first(where: { $0.npub == npub }) {
                content(peer)
            } else {
                ContentUnavailableView(
                    "Peer gone",
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text("The node dropped this link. Peers change on their own."))
            }
        }
        .navigationTitle(store.status.peers.first { $0.npub == npub }?.title ?? "Peer")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.startPolling() }
    }

    @ViewBuilder
    private func content(_ peer: FipsMeshPeer) -> some View {
        let q = LinkQuality(peer)
        Section {
            HStack(spacing: 14) {
                StatusDot(color: peer.link.color, size: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(peer.link.label).font(.headline)
                    Text(peer.linkedSince.map { "for \(MeshFormat.duration(Date.now.timeIntervalSince($0)))" } ?? "not linked yet")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let ms = peer.srttMs, peer.link == .up {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(ms)")
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(q.color)
                        Text("ms · \(q.word)").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Latency \(ms) milliseconds, \(q.word)")
                }
            }
            .padding(.vertical, 4)
        }

        Section("Link") {
            HStack {
                Text("Transport")
                Spacer()
                Image(systemName: peer.transportSymbol).foregroundStyle(.secondary)
                Text(peer.transport.rawValue).foregroundStyle(.secondary)
            }
            HStack {
                Text("Address")
                Spacer()
                Text(peer.transportAddress)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            LabeledContent("Last heard", value: MeshFormat.ago(peer.lastSeen))
            LabeledContent("Received", value: MeshFormat.bytes(peer.bytesIn))
            LabeledContent("Sent", value: MeshFormat.bytes(peer.bytesOut))
        }

        Section {
            if peer.advertRelays.isEmpty {
                Label("Found nearby, no relay involved", systemImage: peer.transportSymbol)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(peer.advertRelays) { seen in
                    HStack {
                        Image(systemName: "dot.radiowaves.up.forward")
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        Text(MeshFormat.relayHost(seen.relay)).font(.subheadline)
                        Spacer()
                        Text(MeshFormat.ago(seen.seenAt))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Found on")
        } footer: {
            Text(peer.advertRelays.isEmpty
                 ? "This peer was found on the local network or over Bluetooth."
                 : "Relays where this peer's mesh advert (kind 37195) was seen, newest first.")
        }

        Section {
            Text(originText(peer.origin))
                .font(.subheadline)
        } header: {
            Text("Why this peer")
        }

        Section {
            VStack(alignment: .leading, spacing: 10) {
                NodeKeyBadge()
                CopyableKey(npub: peer.npub)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Peer's node key")
        } footer: {
            Text("The other node's mesh key, not a person's Nostr address.")
        }
    }

    private func originText(_ o: FipsMeshPeer.Origin) -> String {
        switch o {
        case .recommended:
            "One of the recommended public nodes, chosen for this phone. Not pinned: the node replaces it if it stops answering."
        case .discovered:
            "Picked automatically from an advert. Not pinned: the node may swap it for another peer later."
        case .nearby:
            "Another FIPS node close by. Linked directly, without the internet."
        }
    }
}
