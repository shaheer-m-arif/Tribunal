import SwiftUI
import UIKit

/// Notitia brand standard v2 ("Register"). Source: the Notitia Design Pack v2.
///
/// Rules this file enforces for the rest of the app:
/// - Every colour comes from the ten tokens below. No other colour literal exists anywhere else (scripts/brand-audit.sh).
/// - Light is the default; dark follows the system setting.
/// - `gain` and `loss` appear only on figures, their arrows, and verdict words. `seal` appears in exactly three places:
///   the header mark, the verdict stamp, and generated documents.
/// - Display type is a serif at 20pt and up; interface type is a sans; amounts use tabular figures.
enum Theme {
    // MARK: Tokens (light / dark)

    static let paper = Color(light: 0xF4F0E6, dark: 0x121110)
    static let sheet = Color(light: 0xFBF9F3, dark: 0x1B1A17)
    static let vellum = Color(light: 0xEAE4D6, dark: 0x26241F)
    static let rule = Color(light: 0xD8D0BF, dark: 0x34312B)
    static let ink = Color(light: 0x1A1714, dark: 0xEEE9DF)
    static let inkSoft = Color(light: 0x5A534A, dark: 0xA59D90)
    static let inkFaint = Color(light: 0x6B6458, dark: 0x968E7F)
    static let seal = Color(light: 0x7A1E2B, dark: 0xD06B76)
    static let gain = Color(light: 0x2B6A45, dark: 0x6DBE8C)
    static let loss = Color(light: 0xB4232A, dark: 0xF0767A)

    /// Signed figures: gain, loss, or soft ink when flat or unknown.
    static func direction(_ value: Double?) -> Color {
        guard let value, value != 0 else { return inkSoft }
        return value > 0 ? gain : loss
    }

    /// "▲" / "▼" for a signed figure, so colour is never the only signal.
    static func arrow(_ value: Double?) -> String {
        guard let value, value != 0 else { return "" }
        return value > 0 ? "▲" : "▼"
    }

    // MARK: Type

    /// Interface and body. 15pt.
    static let body = Font.system(size: 15, weight: .regular)
    /// Secondary text and table rows. 13pt.
    static let small = Font.system(size: 13, weight: .regular)
    /// Small uppercase labels. Callers set the text uppercase; tracking is applied by `LabelText`.
    static let label = Font.system(size: 12, weight: .medium)
    /// References, tickers and IDs. Never for amounts.
    static let ref = Font.system(size: 13, weight: .regular, design: .monospaced)

    /// Display serif. Only used at 20pt and up.
    static func display(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: max(size, 20), weight: weight, design: .serif)
    }

    // MARK: Spacing steps

    enum Space {
        static let s4: CGFloat = 4
        static let s8: CGFloat = 8
        static let s12: CGFloat = 12
        static let s16: CGFloat = 16
        static let s24: CGFloat = 24
        static let s32: CGFloat = 32
        static let s48: CGFloat = 48
    }

    static let radius: CGFloat = 6
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Components

/// Small uppercase label: 12pt, tracking 0.06em, Ink Faint.
struct LabelText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(Theme.label)
            .tracking(0.72)
            .foregroundStyle(Theme.inkFaint)
    }
}

/// A ruled section: small label, a 1pt rule underneath, then content. Not a box.
struct Panel<Content: View>: View {
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            if let title {
                VStack(alignment: .leading, spacing: Theme.Space.s8) {
                    LabelText(title)
                    Rectangle().fill(Theme.rule).frame(height: 1)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Raised surface for grouped controls. Used sparingly and never nested.
struct Sheet<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(Theme.Space.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.sheet)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.rule, lineWidth: 1))
    }
}

/// Ledger row: 52pt minimum, hairline beneath, name left, figure right.
struct LedgerRow<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing

    init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.s12) {
            leading
            Spacer(minLength: Theme.Space.s8)
            trailing
        }
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

/// Small bordered label: session state, stance chips.
struct Chip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(Theme.label)
            .tracking(0.5)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.8), lineWidth: 1))
    }
}

/// Primary button: Ink fill, Paper text, 36pt, radius 6. One per screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.paper)
            .padding(.horizontal, Theme.Space.s16)
            .frame(minHeight: 36)
            .background(Theme.ink.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }
}

/// Secondary button: transparent, Rule border, Ink text.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.ink.opacity(isEnabled ? 1 : 0.4))
            .padding(.horizontal, Theme.Space.s16)
            .frame(minHeight: 36)
            .background(configuration.isPressed ? Theme.vellum : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.rule, lineWidth: 1))
    }
}

// MARK: - Seal

/// The Notitia seal. A circle with a serif N and, at large sizes, the company line set around the ring.
/// Below 48pt the ring text is dropped (it is unreadable), per the design pack.
struct SealView: View {
    var size: CGFloat = 24

    private static let ring = Array("CLARUS · QUIA · PERITUS · MMXXVI · ")

    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: max(1, size * 0.017)).frame(width: size, height: size)
            Circle().stroke(lineWidth: max(0.5, size * 0.006)).frame(width: size * 0.83, height: size * 0.83)
            Circle().stroke(lineWidth: max(0.5, size * 0.006)).frame(width: size * 0.52, height: size * 0.52)
            if size >= 48 {
                ForEach(Array(Self.ring.enumerated()), id: \.offset) { index, character in
                    Text(String(character))
                        .font(.system(size: size * 0.075, weight: .regular, design: .serif))
                        .offset(y: -size * 0.34)
                        .rotationEffect(.degrees(Double(index) / Double(Self.ring.count) * 360))
                }
            }
            Text("N")
                .font(.system(size: size * 0.27, weight: .medium, design: .serif))
        }
        .frame(width: size, height: size)
        .foregroundStyle(Theme.seal)
        .accessibilityElement()
        .accessibilityLabel("Notitia seal")
    }
}

/// Wordmark: NOTITIA in serif capitals, tracked 0.18em, with the venture name in sans.
struct Wordmark: View {
    var venture: String = "Tribunal"

    var body: some View {
        HStack(spacing: Theme.Space.s8) {
            SealView(size: 24)
            Text("NOTITIA")
                .font(.system(size: 20, weight: .medium, design: .serif))
                .tracking(3.6)
                .foregroundStyle(Theme.ink)
            Text(venture)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Theme.inkSoft)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Presses the seal onto a confirmation: 240ms, scale 1.15 to 1.0 with opacity 0 to 1, no bounce.
/// Under reduced motion it simply appears.
struct SealStamp: View {
    var size: CGFloat = 72
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressed = false

    var body: some View {
        SealView(size: size)
            .scaleEffect(pressed || reduceMotion ? 1 : 1.15)
            .opacity(pressed || reduceMotion ? 1 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.24)) { pressed = true }
            }
    }
}
