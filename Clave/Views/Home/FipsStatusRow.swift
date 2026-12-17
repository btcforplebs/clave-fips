import SwiftUI

/// What the Home screen says about FIPS. It reads the same Node check that
/// keeps Show QR blank (`FipsSignerNode.state`), so Home and Connect never
/// disagree.
enum FipsHomeStatus: Equatable {
    case connected
    case checking
    case notRunning

    init(_ state: FipsSignerNode.State) {
        switch state {
        case .running: self = .connected
        case .starting: self = .checking
        case .off, .failed: self = .notRunning
        }
    }

    var title: String {
        switch self {
        case .connected: "Connected to FIPS"
        case .checking: "Checking for FIPS Node…"
        case .notRunning: "FIPS Node not running"
        }
    }

    /// Only the not-running state offers the FIPS Node download.
    var showsGetNode: Bool { self == .notRunning }

    /// FIPS Node's TestFlight public beta (App Store Connect group
    /// "Public beta" f725909a).
    static let getNodeURL = URL(string: "https://testflight.apple.com/join/9tkbwKw8")!
    static let getNodeTitle = "Get FIPS Node (TestFlight)"
}

/// Always-on FIPS status on Home: a glowing dot and a line, plus the
/// FIPS Node download when the node isn't there.
struct FipsStatusRow: View {
    let status: FipsHomeStatus
    @Environment(\.openURL) private var openURL

    private var color: Color {
        switch status {
        case .connected: NV.mint
        case .checking: NV.periwinkle
        case .notRunning: NV.amber
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Circle()
                    .fill(color)
                    .frame(width: 9, height: 9)
                    .shadow(color: color, radius: 5)
                    .accessibilityHidden(true)
                Text(status.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(status.title)
            .accessibilityIdentifier("fips-status")

            if status.showsGetNode {
                Button {
                    openURL(FipsHomeStatus.getNodeURL)
                } label: {
                    Label(FipsHomeStatus.getNodeTitle, systemImage: "arrow.down.app")
                }
                .buttonStyle(NightOutlineButtonStyle())
                .accessibilityHint("Opens the FIPS Node public beta in TestFlight")
                .accessibilityIdentifier("fips-get-node")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(color.opacity(0.28), lineWidth: 1))
        .animation(.easeInOut(duration: 0.2), value: status)
    }
}
