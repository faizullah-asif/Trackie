import SwiftUI

/// Trackie's visual language intentionally mirrors Walkie's palette, surfaces,
/// typography, spacing, and card treatment.
enum TrackieTheme {
    static let primary = Color.dynamic(light: 0x34C759, dark: 0x30D158)
    static let secondaryAccent = Color.dynamic(light: 0x32ADE6, dark: 0x64D2FF)
    static let heart = Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)
    static let flame = Color.dynamic(light: 0xFF9500, dark: 0xFF9F0A)
    static let gold = Color.dynamic(light: 0xFFCC00, dark: 0xFFD60A)
    static let purple = Color.dynamic(light: 0xAF52DE, dark: 0xBF5AF2)
    static let mint = Color.dynamic(light: 0x00C7BE, dark: 0x63E6E2)
    static let blue = Color.dynamic(light: 0x007AFF, dark: 0x0A84FF)

    static let task = blue
    static let habit = purple
    static let calendar = flame
    static let insight = mint

    static let background = Color.dynamic(light: 0xF2F2F7, dark: 0x000000)
    static let card = Color.dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let secondarySurface = Color.dynamic(light: 0xE9E9EE, dark: 0x2C2C2E)
    static let secondary = Color.secondary
    static let tertiary = Color(uiColor: .tertiaryLabel)
    static let border = Color.primary.opacity(0.08)
    static let cardShadow = Color.black.opacity(0.06)

    static let paletteHex = TrackieColorPalette.walkieCoreHex

    static let palette: [Color] = [
        primary, secondaryAccent, heart, flame, gold, purple, mint, blue
    ]

    static func paletteIndex(for seed: String) -> Int {
        let value = seed.utf8.reduce(UInt64(5_381)) { (($0 << 5) &+ $0) &+ UInt64($1) }
        return Int(value % UInt64(palette.count))
    }

    static func color(for seed: String) -> Color {
        palette[paletteIndex(for: seed)]
    }

    static func hex(for seed: String) -> String {
        paletteHex[paletteIndex(for: seed)]
    }

    static func areaFill(_ color: Color) -> LinearGradient {
        LinearGradient(
            colors: [color.opacity(0.32), color.opacity(0.02)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static func heroGradient(_ color: Color) -> LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.72)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static func badgeGradient(_ color: Color) -> LinearGradient {
        LinearGradient(
            colors: [color.opacity(0.95), color.opacity(0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    enum Metrics {
        static let cardCornerRadius: CGFloat = 20
        static let cardPadding: CGFloat = 16
        static let sectionSpacing: CGFloat = 20
        static let cardShadowRadius: CGFloat = 10
    }
}

struct TrackieCard<Content: View>: View {
    var padding: CGFloat = TrackieTheme.Metrics.cardPadding
    let content: Content

    init(padding: CGFloat = TrackieTheme.Metrics.cardPadding,
         @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: TrackieTheme.Metrics.cardCornerRadius, style: .continuous)
                    .fill(TrackieTheme.card)
            )
            .shadow(
                color: TrackieTheme.cardShadow,
                radius: TrackieTheme.Metrics.cardShadowRadius,
                x: 0,
                y: 4
            )
    }
}

struct TrackieSection<Content: View, Accessory: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.title3).weight(.semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                }
                Spacer()
                accessory
            }
            content
        }
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    let detail: String
    let icon: String
    let color: Color

    var body: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
                Text(value)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(TrackieTheme.heroGradient(color))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(TrackieTheme.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ProgressRing: View {
    let progress: Double
    let color: Color
    let value: String
    let caption: String

    var body: some View {
        ZStack {
            Circle().stroke(TrackieTheme.secondarySurface, lineWidth: 12)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(
                    TrackieTheme.heroGradient(color),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(value)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(TrackieTheme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension Color {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    /// Exact normalized colors are preserved so presets, imported calendars, and
    /// native ColorPicker selections share one stable storage format.
    init(hex: String) {
        let normalized = TrackieColorPalette.normalize(hex)
        let value = UInt32(normalized.dropFirst(), radix: 16) ?? 0x007AFF
        self = Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }

    /// Persists custom selections using the same compact hex format as imported calendars.
    var hexString: String {
        let resolved = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return "#34C759"
        }
        return String(
            format: "#%02X%02X%02X",
            Int(round(red * 255)),
            Int(round(green * 255)),
            Int(round(blue * 255))
        )
    }

    var accessibleForeground: Color {
        let value = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard value.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.62 ? .black : .white
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
