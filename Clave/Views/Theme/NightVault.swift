import SwiftUI
import CoreImage.CIFilterBuiltins

/// Night Vault: Meshign's look (design round 1, direction A).
/// Dark ink, silver key metal, and the mesh as the room you sign in.
/// One place for the palette and the shared pieces, so the screens stay
/// consistent: backdrop, metal title, eyebrow header, hairline, status pill.
enum NV {
    // Palette (design sheet A).
    static let ink = Color(hex: 0x07061A)
    static let night = Color(hex: 0x1B1650)
    static let keyIndigo = Color(hex: 0x4A3FE0)
    static let periwinkle = Color(hex: 0x8EA2FF)
    static let silver = Color(hex: 0xE8EBFF)
    static let mint = Color(hex: 0x7EF0C0)
    static let amber = Color(hex: 0xFFC27A)
    static let coral = Color(hex: 0xFF8A9A)

    static let muted = silver.opacity(0.56)
    static let faint = silver.opacity(0.35)
    static let hairline = periwinkle.opacity(0.16)
    static let plateEdge = periwinkle.opacity(0.35)

    /// The silver key-metal gradient, for titles and the QR plate.
    static let metal = LinearGradient(
        colors: [.white, Color(hex: 0xE6E9FF), Color(hex: 0x9AA3C9)],
        startPoint: .top, endPoint: .bottom)
    static let plate = LinearGradient(
        stops: [.init(color: .white, location: 0), .init(color: Color(hex: 0xD4DAF2), location: 0.6),
                .init(color: Color(hex: 0x9AA3C9), location: 1)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Backdrop

/// Ink-to-indigo glow with the icon's mesh net drawn faintly over it.
/// Deterministic (fixed seed) so it never shifts between launches.
struct NightBackdrop: View {
    var body: some View {
        ZStack {
            RadialGradient(
                stops: [.init(color: Color(hex: 0x241C6E), location: 0),
                        .init(color: NV.night, location: 0.35),
                        .init(color: NV.ink, location: 0.85)],
                center: UnitPoint(x: 0.3, y: 0), startRadius: 0, endRadius: 900)
            NightBackdrop.net
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private static let net = Canvas { ctx, size in
        var rng = SeededRandom(seed: 11)
        let points = (0..<24).map { _ in
            CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
        }
        var lines = Path()
        for (i, p) in points.enumerated() {
            // Join each point to its two nearest neighbours.
            let near = points.enumerated()
                .filter { $0.offset != i }
                .sorted { hypot($0.element.x - p.x, $0.element.y - p.y) < hypot($1.element.x - p.x, $1.element.y - p.y) }
                .prefix(2)
            for q in near { lines.move(to: p); lines.addLine(to: q.element) }
        }
        ctx.stroke(lines, with: .color(NV.periwinkle.opacity(0.10)), lineWidth: 1)
        for p in points {
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.6, y: p.y - 1.6, width: 3.2, height: 3.2)),
                     with: .color(NV.periwinkle.opacity(0.28)))
        }
    }
}

/// Small LCG: same picture on every launch.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
    }
}

extension View {
    /// The Night Vault page: backdrop behind, lists made transparent.
    func nightPage() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(NightBackdrop())
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Type

/// The app mark plus "Meshign", with an optional trailing piece.
struct NightTopline<Trailing: View>: View {
    var trailing: Trailing
    init(@ViewBuilder trailing: () -> Trailing) { self.trailing = trailing() }

    var body: some View {
        HStack {
            HStack(spacing: 10) {
                Image("ClaveLogo")
                    .resizable()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text("Meshign")
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(NV.silver)
            }
            Spacer()
            trailing
        }
    }
}

extension NightTopline where Trailing == EmptyView {
    init() { self.init { EmptyView() } }
}

/// Big silver page title.
struct MetalTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 34, weight: .bold))
            .tracking(-0.6)
            .foregroundStyle(NV.metal)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Spaced uppercase section label.
struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(2.2)
            .foregroundStyle(NV.periwinkle)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(NV.hairline).frame(height: 1) }
}

/// Glowing dot + label, e.g. "FIPS Node on".
struct GlowPill: View {
    let text: String
    var color: Color = NV.mint
    var filled = true

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
                .shadow(color: color, radius: 4)
            Text(text).font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, filled ? 10 : 0)
        .padding(.vertical, filled ? 5 : 0)
        .background(filled ? color.opacity(0.12) : .clear, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// A row of big numbers with labels, split by hairlines.
struct NightStats: View {
    struct Item: Identifiable {
        var id: String { label }
        let value: String
        let label: String
        var color: Color = NV.silver
    }
    let items: [Item]

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    HStack(spacing: 0) {
                        if i > 0 { Rectangle().fill(NV.hairline).frame(width: 1).padding(.trailing, 14) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.value)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(item.color)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(item.label)
                                .font(.system(size: 12))
                                .foregroundStyle(NV.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 12)
            .fixedSize(horizontal: false, vertical: true)
            Hairline()
        }
    }
}

/// Outlined capsule button on the dark page.
struct NightOutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(NV.silver)
            .frame(maxWidth: .infinity, minHeight: 50)
            .overlay(Capsule().stroke(NV.plateEdge, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - QR

enum NightQR {
    /// Ink-on-clear QR with high error correction, so the logo in the
    /// middle doesn't break scanning.
    static func image(for content: String) -> Image {
        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(content.utf8)
        qr.correctionLevel = "H"
        let tint = CIFilter.falseColor()
        tint.inputImage = qr.outputImage
        tint.color0 = CIColor(red: 0x16 / 255, green: 0x12 / 255, blue: 0x3F / 255)
        tint.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        guard let out = tint.outputImage,
              let cg = CIContext().createCGImage(out, from: out.extent) else {
            return Image(systemName: "xmark.circle")
        }
        return Image(uiImage: UIImage(cgImage: cg))
    }
}
