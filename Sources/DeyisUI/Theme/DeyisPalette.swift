import DeyisCore
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Adaptive Anatolian Manuscript × İznik Ceramic color palette.
///
/// Light mode evokes hand-burnished Warm Parchment (`#F7F1E3`) with mineral İznik pigments;
/// dark mode shifts to Ottoman Indigo Night (`#12151E`) with luminous glazed highlights.
/// Zero image or asset-catalog dependencies.
public enum DeyisPalette {
    // MARK: - Adaptive Surfaces & Inks

    /// Primary canvas background (`#F7F1E3` light / `#12151E` dark).
    public static let parchment = adaptiveColor(light: 0xF7F1E3, dark: 0x12151E)

    /// Elevated saying card surface (`#FFFDF7` light / `#1B2030` dark).
    public static let cardSurface = adaptiveColor(light: 0xFFFDF7, dark: 0x1B2030)

    /// Secondary inset panel surface (`#F1E9D6` light / `#22283B` dark).
    public static let recessedSurface = adaptiveColor(light: 0xF1E9D6, dark: 0x22283B)

    /// Primary serif saying & heading ink (`#1C1917` light / `#F4EFE4` dark).
    public static let inkPrimary = adaptiveColor(light: 0x1C1917, dark: 0xF4EFE4)

    /// Secondary commentary & explanation ink (`#575049` light / `#B2ABA0` dark).
    public static let inkSecondary = adaptiveColor(light: 0x575049, dark: 0xB2ABA0)

    /// Subtle caption & metadata ink (`#7E756B` light / `#8B92A3` dark).
    public static let inkMuted = adaptiveColor(light: 0x7E756B, dark: 0x8B92A3)

    /// Crisp manuscript hairline border (`#E2D7C0` light / `#2C3449` dark).
    public static let hairline = adaptiveColor(light: 0xE2D7C0, dark: 0x2C3449)

    // MARK: - İznik Mineral Pigments

    /// Primary İznik turquoise glaze (`#0D7C7A` light / `#2FB3B0` dark).
    public static let iznikTurquoise = adaptiveColor(light: 0x0D7C7A, dark: 0x2FB3B0)

    /// Anatolian pomegranate crimson (`#B9322C` light / `#E05A52` dark).
    public static let pomegranate = adaptiveColor(light: 0xB9322C, dark: 0xE05A52)

    /// Illuminated manuscript saffron gold (`#C4841D` light / `#E6AE4C` dark).
    public static let saffronGold = adaptiveColor(light: 0xC4841D, dark: 0xE6AE4C)

    /// Ottoman lapis lazuli cobalt (`#1E3A6E` light / `#5C85D6` dark).
    public static let ottomanLapis = adaptiveColor(light: 0x1E3A6E, dark: 0x5C85D6)

    /// Kiln-fired Anatolian terracotta (`#B8532F` light / `#DF7A56` dark).
    public static let terracotta = adaptiveColor(light: 0xB8532F, dark: 0xDF7A56)

    /// Aegean olive leaf green (`#4A6B41` light / `#7DA671` dark).
    public static let oliveLeaf = adaptiveColor(light: 0x4A6B41, dark: 0x7DA671)

    /// Companion ceramic mulberry pigment for friendship weaves (`#7E3A5D` light / `#C47BA0` dark).
    public static let mulberrySilk = adaptiveColor(light: 0x7E3A5D, dark: 0xC47BA0)

    /// Companion deep cedar slate pigment for prudence shields (`#3A5A6B` light / `#6EA0B8` dark).
    public static let cedarSlate = adaptiveColor(light: 0x3A5A6B, dark: 0x6EA0B8)

    // MARK: - Theme & Mood Pigment Mapping

    /// Returns the signature mineral pigment assigned to each of the 8 `SayingTheme` categories.
    public static func pigment(for theme: SayingTheme) -> Color {
        switch theme {
        case .sabir: return iznikTurquoise
        case .bilgelik: return saffronGold
        case .dostluk: return mulberrySilk
        case .emek: return terracotta
        case .tedbir: return cedarSlate
        case .zaman: return ottomanLapis
        case .gonul: return pomegranate
        case .doga: return oliveLeaf
        }
    }

    /// Returns a gentle translucent wash matching a theme's pigment.
    public static func wash(for theme: SayingTheme, opacity: Double = 0.12) -> Color {
        pigment(for: theme).opacity(opacity)
    }

    /// Returns a harmonious pigment accent for each `SayingMood` quick-filter pill.
    public static func pigment(for mood: SayingMood) -> Color {
        switch mood {
        case .patience: return iznikTurquoise
        case .freshStart: return saffronGold
        case .friendship: return mulberrySilk
        case .hardship: return ottomanLapis
        case .wiseWords: return cedarSlate
        case .effort: return terracotta
        case .caution: return oliveLeaf
        case .gratitude: return pomegranate
        }
    }

    // MARK: - Hex & Adaptive Color Construction

    /// Creates a static RGB `Color` from a 24-bit hex integer (e.g., `0xF7F1E3`).
    public static func hex(_ value: UInt32, opacity: Double = 1.0) -> Color {
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }

    /// Creates an adaptive Light/Dark `Color` without an asset catalog, working on iOS 17+ and macOS 14+.
    public static func adaptiveColor(light: UInt32, dark: UInt32) -> Color {
        #if os(iOS)
        return Color(
            uiColor: UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: 1.0
                )
            }
        )
        #elseif os(macOS)
        return Color(
            nsColor: NSColor(name: nil) { appearance in
                let match = appearance.bestMatch(from: [.darkAqua, .aqua])
                let hex = match == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: 1.0
                )
            }
        )
        #else
        return hex(light)
        #endif
    }
}

/// Editorial Dynamic Type typography system using native Apple New York (`.serif`) and SF Pro.
public enum DeyisTypography {
    /// Hero proverb display in Apple New York serif.
    public static let proverbHero = Font.system(.title, design: .serif).weight(.semibold)

    /// Card-level Turkish proverb display in Apple New York serif.
    public static let proverbCard = Font.system(.title2, design: .serif).weight(.semibold)

    /// Compact list Turkish proverb display in Apple New York serif.
    public static let proverbRow = Font.system(.headline, design: .serif).weight(.semibold)

    /// Editorial section heading.
    public static let sectionHeading = Font.system(.title3, design: .serif).weight(.semibold)

    /// Vivid literal translation styling.
    public static let literalQuote = Font.system(.subheadline, design: .serif).italic()

    /// Primary explanation body text.
    public static let body = Font.system(.body, design: .default)

    /// Secondary commentary text.
    public static let commentary = Font.system(.subheadline, design: .default)

    /// Tactile pill / badge text using SF Pro Rounded.
    public static let badge = Font.system(.caption, design: .rounded).weight(.semibold)

    /// Micro uppercase colophon / kicker label.
    public static let kicker = Font.system(.caption2, design: .rounded).weight(.bold)
}

/// Cross-platform tactile haptics (active on iOS, silent no-op on macOS).
@MainActor
public enum DeyisHaptics {
    public static func lightTap() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    public static func mediumTap() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    public static func success() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        #endif
    }

    public static func error() {
        #if os(iOS)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.error)
        #endif
    }
}

public extension View {
    /// Applies inline navigation bar title display mode on iOS while compiling cleanly on macOS.
    @ViewBuilder
    func deyisInlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
