import SwiftUI

/// Routes pushed from Settings into the FIPS screens.
enum MeshNavTarget: Hashable {
    case node
    case peers
    case peer(npub: String)
}

/// Section anchors for the "at a glance" tiles.
enum SettingsAnchor: String, Hashable {
    case mesh, keys, paired
}

// MARK: - Formatting

enum MeshFormat {
    static func shortNpub(_ npub: String) -> String {
        guard npub.count > 20 else { return npub }
        return String(npub.prefix(10)) + "…" + String(npub.suffix(6))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        let h = s / 3600, m = (s % 3600) / 60
        if h < 24 { return m == 0 ? "\(h) h" : "\(h) h \(m) min" }
        return "\(h / 24) d \(h % 24) h"
    }

    static func ago(_ date: Date, now: Date = .now) -> String {
        let s = now.timeIntervalSince(date)
        if s < 5 { return "just now" }
        return duration(s) + " ago"
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func relayHost(_ url: String) -> String {
        url.replacingOccurrences(of: "wss://", with: "")
            .replacingOccurrences(of: "ws://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

// MARK: - Link quality

enum LinkQuality {
    case good, fair, slow, none

    init(_ peer: FipsMeshPeer) {
        guard peer.link == .up, let ms = peer.srttMs else { self = .none; return }
        switch ms {
        case ..<80: self = .good
        case ..<200: self = .fair
        default: self = .slow
        }
    }

    var color: Color {
        switch self {
        case .good: .green
        case .fair: .orange
        case .slow: .red
        case .none: .secondary
        }
    }

    var word: String {
        switch self {
        case .good: "Fast"
        case .fair: "OK"
        case .slow: "Slow"
        case .none: ""
        }
    }
}

extension FipsMeshPeer.Link {
    var label: String {
        switch self {
        case .up: "Linked"
        case .connecting: "Connecting"
        case .stale: "Going quiet"
        }
    }

    var color: Color {
        switch self {
        case .up: .green
        case .connecting: .blue
        case .stale: .orange
        }
    }
}

extension FipsMeshPeer {
    var title: String { displayName ?? MeshFormat.shortNpub(npub) }

    var transportSymbol: String {
        switch transport {
        case .udp, .tcp, nil: "globe"
        case .ble: "antenna.radiowaves.left.and.right"
        case .lan: "wifi"
        }
    }
}

extension FipsMeshStatus {
    var linkedCount: Int { peers.filter { $0.link == .up }.count }

    /// Linked first (fastest on top), then connecting, then going quiet.
    var sortedPeers: [FipsMeshPeer] {
        peers.sorted { a, b in
            func rank(_ p: FipsMeshPeer) -> Int {
                switch p.link { case .up: 0; case .connecting: 1; case .stale: 2 }
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return (a.srttMs ?? .max) < (b.srttMs ?? .max)
        }
    }

    /// Relay -> how many current peers had their advert seen there.
    var peersPerRelay: [(relay: String, count: Int)] {
        discoveryRelays.map { relay in
            (relay, peers.filter { $0.advertRelays.contains { $0.relay == relay } }.count)
        }
    }
}

// MARK: - Small views

/// A status dot with a soft halo, so it reads at a glance in light and dark.
struct StatusDot: View {
    var color: Color
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .background(Circle().fill(color.opacity(0.25)).frame(width: size * 1.9, height: size * 1.9))
            .frame(width: size * 1.9, height: size * 1.9)
            .accessibilityHidden(true)
    }
}

/// The pill that marks a key as the node's mesh key, so it is never read as
/// the user's Nostr address.
struct NodeKeyBadge: View {
    var body: some View {
        Text("NODE KEY")
            .font(.system(size: 10, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(.teal)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.teal.opacity(0.15)))
            .accessibilityLabel("Node key")
    }
}

/// Banner shown while the screens read the mock source (DEBUG stills only).
struct MeshPreviewBanner: View {
    var body: some View {
        Label("Design preview: sample peers and relays, not live data", systemImage: "paintpalette")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// One peer in a list: status, name, how it is reached, which relays found
/// it, and latency on the right.
struct MeshPeerRow: View {
    let peer: FipsMeshPeer

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(color: peer.link.color, size: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        var parts = [peer.transport?.rawValue ?? peer.transportAddress].compactMap { $0 }
        if peer.origin == .nearby {
            parts.append("nearby")
        } else if let first = peer.advertRelays.first {
            let more = peer.advertRelays.count > 1 ? " +\(peer.advertRelays.count - 1)" : ""
            parts.append("via \(MeshFormat.relayHost(first.relay))\(more)")
        }
        return parts.isEmpty ? MeshFormat.shortNpub(peer.npub) : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        switch peer.link {
        case .up:
            if let ms = peer.srttMs {
                Text("\(ms) ms")
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(LinkQuality(peer).color)
            }
        case .connecting:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Connecting").font(.caption).foregroundStyle(.secondary)
            }
        case .stale:
            Text("Quiet \(MeshFormat.duration(Date.now.timeIntervalSince(peer.lastSeen)))")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

/// A copyable npub, monospaced, wrapped in full.
struct CopyableKey: View {
    let npub: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(npub)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = npub
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                copied = true
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(copied ? "Copied" : "Copy key")
        }
    }
}
