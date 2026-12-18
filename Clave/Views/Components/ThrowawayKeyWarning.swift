import SwiftUI

/// Shared copy for the pre-TestFlight "throwaway key only" warning. Every
/// surface that accepts a pasted or imported nsec shows the banner above the
/// key field and asks for this confirmation before importing. Generating a
/// fresh key is never gated — a generated key is a throwaway by definition.
enum ThrowawayKeyWarning {
    static let title = "Experimental"
    static let message = "Use a throwaway key only, never your real nsec."
    static let confirmTitle = "Import a throwaway key?"
    static let confirmMessage = "Meshign is experimental. Only import a key you can afford to lose — never your real nsec."
    static let confirmButton = "I understand, this is a throwaway key"
}

/// Big red banner shown directly above every nsec entry field. White text on
/// a fixed deep red (#C62828, 5.6:1 against white — WCAG AA at
/// any size) so it reads the same in light and dark mode and can't be
/// mistaken for decorative chrome.
struct ThrowawayKeyBanner: View {
    private static let fill = Color(red: 0.776, green: 0.157, blue: 0.157)

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(ThrowawayKeyWarning.title)
                    .font(.headline.weight(.heavy))
                    .textCase(.uppercase)
                Text(ThrowawayKeyWarning.message)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning. \(ThrowawayKeyWarning.title). \(ThrowawayKeyWarning.message)")
        .accessibilityIdentifier("throwawayKeyBanner")
    }
}

#Preview {
    ThrowawayKeyBanner().padding()
}
