import SwiftUI
import UIKit

/// DESIGN.md "Visual language" tokens, light and dark.
enum Theme {
    static let bg = Color(light: 0xF7F4EF, dark: 0x12100E)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1C1916)
    static let surface2 = Color(light: 0xEFEAE2, dark: 0x26221E)
    static let text = Color(light: 0x1B1712, dark: 0xF4EFE8)
    static let muted = Color(light: 0x7A7065, dark: 0xA0968A)
    static let border = Color(light: 0xE4DDD2, dark: 0x2F2A25)
    static let accent = Color(light: 0xFF5A1F, dark: 0xFF6A33)
    static let accentText = Color(light: 0xFFFFFF, dark: 0xFFFFFF)
    static let good = Color(light: 0x1E8E5A, dark: 0x3DBE7E)
    static let bad = Color(light: 0xD93B3B, dark: 0xFF6B6B)
    /// Second stop of the shared-AI gradient border (accent → amber).
    static let amber = Color(light: 0xFFB020, dark: 0xFFC247)

    static let uiBg = UIColor(light: 0xF7F4EF, dark: 0x12100E)
    static let uiText = UIColor(light: 0x1B1712, dark: 0xF4EFE8)
    static let uiAccent = UIColor(light: 0xFF5A1F, dark: 0xFF6A33)

    static var aiGradient: LinearGradient {
        LinearGradient(colors: [accent, amber], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    enum Radius {
        static let card: CGFloat = 18
        static let bubble: CGFloat = 22
        static let input: CGFloat = 12
    }

    /// Spacing scale 4 / 8 / 12 / 16 / 24 / 32.
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Fonts {
        static let wordmark = Font.system(size: 64, weight: .black, design: .rounded)
        static let largeTitle = Font.system(size: 34, weight: .bold, design: .rounded)
        static let title = Font.system(size: 22, weight: .bold, design: .rounded)
        static let headline = Font.system(size: 17, weight: .semibold, design: .rounded)
        static let body = Font.system(size: 17)
        static let bodySmall = Font.system(size: 16)
        static let caption = Font.system(size: 13)
        static let captionBold = Font.system(size: 13, weight: .semibold)
    }

    /// Rounded large/inline titles in navigation bars and the warm background everywhere.
    @MainActor
    static func configureAppearance() {
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = uiBg
        nav.shadowColor = .clear
        let large = UIFont.systemFont(ofSize: 34, weight: .bold).rounded
        let inline = UIFont.systemFont(ofSize: 17, weight: .semibold).rounded
        nav.largeTitleTextAttributes = [.font: large, .foregroundColor: uiText]
        nav.titleTextAttributes = [.font: inline, .foregroundColor: uiText]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = uiAccent
    }
}

extension UIFont {
    var rounded: UIFont {
        guard let descriptor = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    convenience init(light: UInt32, dark: UInt32) {
        self.init { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        }
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor(light: light, dark: dark))
    }

    /// Member colours arrive as "#RRGGBB".
    init(hexString: String?, fallback: Color = Theme.muted) {
        guard var text = hexString?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { self = fallback; return }
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { self = fallback; return }
        self.init(uiColor: UIColor(hex: value))
    }
}

// MARK: - Card style

struct CardBackground: ViewModifier {
    var padding: CGFloat = Theme.Spacing.l
    var radius: CGFloat = Theme.Radius.card

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

extension View {
    func card(padding: CGFloat = Theme.Spacing.l, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(CardBackground(padding: padding, radius: radius))
    }

    /// Screen background that also fills behind the safe areas.
    func shoutBackground() -> some View {
        background(Theme.bg.ignoresSafeArea())
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.headline)
            .foregroundStyle(Theme.accentText)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(color.opacity(isEnabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.headline)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Small pill buttons (quick actions, chips).
struct CapsuleButtonStyle: ButtonStyle {
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(filled ? Theme.accentText : Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(filled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface2), in: Capsule())
            .overlay(Capsule().strokeBorder(filled ? Color.clear : Theme.border, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var shoutPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var shoutSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static var shoutCapsule: CapsuleButtonStyle { CapsuleButtonStyle() }
    static var shoutCapsuleFilled: CapsuleButtonStyle { CapsuleButtonStyle(filled: true) }
}

// MARK: - Inputs

struct ShoutFieldStyle: ViewModifier {
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .font(Theme.Fonts.body)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(tint ?? Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

extension View {
    func shoutField(tint: Color? = nil) -> some View { modifier(ShoutFieldStyle(tint: tint)) }
}

/// Section header used on cards-over-lists screens.
struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.Fonts.title)
                .foregroundStyle(Theme.text)
            Spacer()
            if let trailing {
                Text(trailing).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
            }
        }
    }
}
