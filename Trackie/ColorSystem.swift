import SwiftUI

enum TrackieColorSource: String, CaseIterable, Codable, Identifiable {
    case defaultColor
    case custom
    case habitCategory
    case calendarTag
    case taskFolder

    var id: String { rawValue }
    var title: String {
        switch self {
        case .defaultColor: "Trackie default"
        case .custom: "Custom"
        case .habitCategory: "Habit category"
        case .calendarTag: "Calendar or tag"
        case .taskFolder: "Task folder"
        }
    }
    var icon: String {
        switch self {
        case .defaultColor: "arrow.counterclockwise"
        case .custom: "paintpalette.fill"
        case .habitCategory: "square.grid.2x2.fill"
        case .calendarTag: "calendar"
        case .taskFolder: "folder.fill"
        }
    }
}

enum TrackieColorFamily: String, CaseIterable, Identifiable {
    case vibrant = "Vibrant"
    case pastel = "Pastel"
    case nude = "Nude & Earth"
    case neutral = "Neutral"

    var id: String { rawValue }
}

struct TrackieColorPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let hex: String
    let family: TrackieColorFamily
}

enum TrackieColorPalette {
    // Walkie's core accents are retained for high-energy UI and status elements.
    static let walkieCoreHex = [
        "#34C759", "#32ADE6", "#FF2D55", "#FF9500",
        "#FFCC00", "#AF52DE", "#00C7BE", "#007AFF"
    ]

    // Reference-image colors are stored verbatim as stable design tokens.
    static let presets: [TrackieColorPreset] = [
        .init(id: "vibrant-green", name: "Walkie Green", hex: "#34C759", family: .vibrant),
        .init(id: "vibrant-sky", name: "Walkie Sky", hex: "#32ADE6", family: .vibrant),
        .init(id: "vibrant-heart", name: "Walkie Heart", hex: "#FF2D55", family: .vibrant),
        .init(id: "vibrant-orange", name: "Walkie Orange", hex: "#FF9500", family: .vibrant),
        .init(id: "vibrant-gold", name: "Walkie Gold", hex: "#FFCC00", family: .vibrant),
        .init(id: "vibrant-purple", name: "Walkie Purple", hex: "#AF52DE", family: .vibrant),
        .init(id: "vibrant-mint", name: "Walkie Mint", hex: "#00C7BE", family: .vibrant),
        .init(id: "vibrant-blue", name: "Walkie Blue", hex: "#007AFF", family: .vibrant),
        .init(id: "vibrant-teal", name: "Deep Teal", hex: "#0C8E7D", family: .vibrant),
        .init(id: "vibrant-ocean", name: "Ocean", hex: "#1199BF", family: .vibrant),
        .init(id: "vibrant-coral", name: "Coral", hex: "#EF8668", family: .vibrant),
        .init(id: "vibrant-rose", name: "Rose", hex: "#EA5A4F", family: .vibrant),

        .init(id: "pastel-lemon", name: "Lemon", hex: "#FFF689", family: .pastel),
        .init(id: "pastel-sun", name: "Soft Sun", hex: "#F4D35E", family: .pastel),
        .init(id: "pastel-peach", name: "Peach", hex: "#FFB88A", family: .pastel),
        .init(id: "pastel-apricot", name: "Apricot", hex: "#FF9C5B", family: .pastel),
        .init(id: "pastel-blush", name: "Blush", hex: "#FBC2C2", family: .pastel),
        .init(id: "pastel-sage", name: "Sage", hex: "#B4CFA4", family: .pastel),
        .init(id: "pastel-blue", name: "Powder Blue", hex: "#A0C5E3", family: .pastel),
        .init(id: "pastel-denim", name: "Soft Denim", hex: "#81B2D9", family: .pastel),
        .init(id: "pastel-lavender", name: "Lavender", hex: "#BBA6DD", family: .pastel),
        .init(id: "pastel-mint", name: "Mist Mint", hex: "#E3EDE7", family: .pastel),
        .init(id: "pastel-aqua", name: "Aqua", hex: "#ABD9C5", family: .pastel),
        .init(id: "pastel-cloud", name: "Cloud Blue", hex: "#CCDEEB", family: .pastel),
        .init(id: "pastel-periwinkle", name: "Periwinkle", hex: "#C9D3E7", family: .pastel),

        .init(id: "nude-cream", name: "Cream", hex: "#FAF4EE", family: .nude),
        .init(id: "nude-linen", name: "Linen", hex: "#DCD0C3", family: .nude),
        .init(id: "nude-shell", name: "Shell", hex: "#F2E4D7", family: .nude),
        .init(id: "nude-sand", name: "Sand", hex: "#E3C9B5", family: .nude),
        .init(id: "nude-clay", name: "Clay", hex: "#E4CAB5", family: .nude),
        .init(id: "nude-stone", name: "Stone", hex: "#B4AAA1", family: .nude),
        .init(id: "nude-rose", name: "Dusty Rose", hex: "#E39B99", family: .nude),
        .init(id: "nude-terracotta", name: "Terracotta", hex: "#CB7876", family: .nude),
        .init(id: "nude-moss", name: "Moss", hex: "#8BA47C", family: .nude),
        .init(id: "nude-forest", name: "Forest", hex: "#62866C", family: .nude),
        .init(id: "nude-tangerine", name: "Tangerine", hex: "#F67B45", family: .nude),
        .init(id: "nude-rust", name: "Rust", hex: "#BA5139", family: .nude),

        .init(id: "neutral-snow", name: "Snow", hex: "#E1E0DE", family: .neutral),
        .init(id: "neutral-silver", name: "Silver", hex: "#C9C9C9", family: .neutral),
        .init(id: "neutral-slate", name: "Slate", hex: "#8E8F92", family: .neutral),
        .init(id: "neutral-graphite", name: "Graphite", hex: "#626466", family: .neutral),
        .init(id: "neutral-charcoal", name: "Charcoal", hex: "#383A3A", family: .neutral),
        .init(id: "neutral-ink", name: "Ink", hex: "#1E2136", family: .neutral),
        .init(id: "neutral-blue", name: "Steel Blue", hex: "#32769B", family: .neutral),
        .init(id: "neutral-indigo", name: "Indigo", hex: "#4C5588", family: .neutral),
        .init(id: "neutral-plum", name: "Plum", hex: "#64557B", family: .neutral),
        .init(id: "neutral-violet", name: "Muted Violet", hex: "#8C7DA8", family: .neutral),
        .init(id: "neutral-night", name: "Night", hex: "#1B3461", family: .neutral),
        .init(id: "neutral-black", name: "Black", hex: "#040000", family: .neutral)
    ]

    static func presets(in family: TrackieColorFamily) -> [TrackieColorPreset] {
        presets.filter { $0.family == family }
    }

    static func hex(for presetID: String, fallback: String = "#007AFF") -> String {
        presets.first { $0.id == presetID }?.hex ?? normalize(fallback)
    }

    static func normalize(_ value: String, fallback: String = "#007AFF") -> String {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        if raw.count == 3, raw.allSatisfy({ $0.isHexDigit }) {
            return "#" + raw.map { "\($0)\($0)" }.joined()
        }
        guard raw.count == 6, raw.allSatisfy({ $0.isHexDigit }) else {
            let safeFallback = fallback.replacingOccurrences(of: "#", with: "").uppercased()
            return "#" + (safeFallback.count == 6 ? safeFallback : "007AFF")
        }
        return "#" + raw
    }

    static func isValid(_ value: String) -> Bool {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        return (raw.count == 3 || raw.count == 6) && raw.allSatisfy(\.isHexDigit)
    }

    static func defaultHex(for seed: String) -> String {
        let values = presets.filter { $0.family == .vibrant || $0.family == .pastel }.map(\.hex)
        let hash = seed.utf8.reduce(UInt64(5_381)) { (($0 << 5) &+ $0) &+ UInt64($1) }
        return values[Int(hash % UInt64(values.count))]
    }
}

extension String {
    var trackieSortKey: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}

struct TrackieColorPicker: View {
    @Binding var selectedHex: String
    let defaultHex: String
    var restoreTitle = "Restore default"

    private var selectedColorBinding: Binding<Color> {
        Binding(
            get: { Color(hex: selectedHex) },
            set: { selectedHex = $0.hexString }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(hex: selectedHex))
                    .frame(width: 58, height: 58)
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.headline.bold())
                            .foregroundStyle(Color(hex: selectedHex).accessibleForeground)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Color preview").font(.subheadline.weight(.semibold))
                    Text(TrackieColorPalette.normalize(selectedHex))
                        .font(.caption.monospaced())
                        .foregroundStyle(TrackieTheme.secondary)
                }
                Spacer()
                ColorPicker("Color wheel", selection: selectedColorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .accessibilityLabel("Choose a custom color")
            }

            ForEach(TrackieColorFamily.allCases) { family in
                VStack(alignment: .leading, spacing: 9) {
                    Text(family.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TrackieTheme.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 8), spacing: 10) {
                        ForEach(TrackieColorPalette.presets(in: family)) { preset in
                            Button { selectedHex = preset.hex } label: {
                                Circle()
                                    .fill(Color(hex: preset.hex))
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        if TrackieColorPalette.normalize(selectedHex) == preset.hex {
                                            Image(systemName: "checkmark")
                                                .font(.caption2.weight(.black))
                                                .foregroundStyle(Color(hex: preset.hex).accessibleForeground)
                                        }
                                    }
                                    .overlay(Circle().stroke(TrackieTheme.border))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(preset.name)
                        }
                    }
                }
            }

            Button(restoreTitle, systemImage: "arrow.counterclockwise") {
                selectedHex = TrackieColorPalette.normalize(defaultHex)
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}
