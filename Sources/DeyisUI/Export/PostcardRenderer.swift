import CoreGraphics
import DeyisCore
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Curated Anatolian finishes available in Postcard Studio.
public enum PostcardStyle: String, CaseIterable, Sendable, Hashable, Identifiable {
    case warmParchment
    case ottomanIndigo
    case terracottaClay

    public var id: String { rawValue }

    public var titleTR: String {
        switch self {
        case .warmParchment: return "Parşömen"
        case .ottomanIndigo: return "Çini Gece"
        case .terracottaClay: return "Kızıl Toprak"
        }
    }

    public var titleEN: String {
        switch self {
        case .warmParchment: return "Parchment"
        case .ottomanIndigo: return "Indigo Night"
        case .terracottaClay: return "Terracotta"
        }
    }

    public var background: Color {
        switch self {
        case .warmParchment: return DeyisPalette.hex(0xF7F1E3)
        case .ottomanIndigo: return DeyisPalette.hex(0x141928)
        case .terracottaClay: return DeyisPalette.hex(0x331B17)
        }
    }

    public var innerFrame: Color {
        switch self {
        case .warmParchment: return DeyisPalette.hex(0xFFFDF7)
        case .ottomanIndigo: return DeyisPalette.hex(0x1C2236)
        case .terracottaClay: return DeyisPalette.hex(0x41221D)
        }
    }

    public var primaryInk: Color {
        switch self {
        case .warmParchment: return DeyisPalette.hex(0x1C1917)
        case .ottomanIndigo: return DeyisPalette.hex(0xF4EFE4)
        case .terracottaClay: return DeyisPalette.hex(0xFBF3E8)
        }
    }

    public var secondaryInk: Color {
        switch self {
        case .warmParchment: return DeyisPalette.hex(0x575049)
        case .ottomanIndigo: return DeyisPalette.hex(0xB8B2A6)
        case .terracottaClay: return DeyisPalette.hex(0xDFC4B7)
        }
    }

    public var borderAccent: Color {
        switch self {
        case .warmParchment: return DeyisPalette.hex(0xC4841D)
        case .ottomanIndigo: return DeyisPalette.hex(0xE6AE4C)
        case .terracottaClay: return DeyisPalette.hex(0xE89B6C)
        }
    }

    public var patternColor: Color {
        switch self {
        case .warmParchment: return DeyisPalette.hex(0x0D7C7A)
        case .ottomanIndigo: return DeyisPalette.hex(0x5C85D6)
        case .terracottaClay: return DeyisPalette.hex(0xE89B6C)
        }
    }
}

/// 4:5 Anatolian manuscript postcard composition designed for both live preview and crisp PNG export.
public struct PostcardCanvasView: View {
    public let saying: Saying
    public let style: PostcardStyle
    public let languageMode: LanguageDisplayMode

    public init(
        saying: Saying,
        style: PostcardStyle = .warmParchment,
        languageMode: LanguageDisplayMode = .bilingual
    ) {
        self.saying = saying
        self.style = style
        self.languageMode = languageMode
    }

    public var body: some View {
        ZStack {
            style.background

            SeljukStarPattern(
                color: style.patternColor,
                opacity: style == .warmParchment ? 0.055 : 0.09,
                tileSize: 64,
                lineWidth: 0.9
            )

            // Double-ruled inner manuscript frame
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(style.innerFrame.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(style.borderAccent.opacity(0.45), lineWidth: 1.2)
                )
                .padding(22)

            // Four manuscript corner flourishes
            cornerFlourishes
                .padding(32)

            VStack(spacing: 16) {
                HStack(spacing: 8) {
                    Text(saying.kind.titleTR.uppercased())
                    Text("·")
                    Text(saying.theme.titleTR.uppercased())
                }
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundStyle(style.borderAccent)

                IznikMedallion(
                    theme: saying.theme,
                    size: 64,
                    accentOverride: style.borderAccent,
                    showBackdrop: true
                )

                Text("“\(saying.textTR)”")
                    .font(.system(size: 27, weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(style.primaryInk)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Literally: “\(saying.literalEN)”")
                    .font(.system(size: 14, weight: .regular, design: .serif).italic())
                    .multilineTextAlignment(.center)
                    .foregroundStyle(style.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                AnatolianDivider(color: style.borderAccent)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)

                VStack(spacing: 10) {
                    if languageMode != .english {
                        Text(saying.meaningTR)
                            .font(.system(size: 14.5, weight: .regular, design: .default))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(style.primaryInk.opacity(0.92))
                            .lineSpacing(3)
                    }
                    if languageMode != .turkish {
                        Text(saying.meaningEN)
                            .font(.system(size: 14, weight: .regular, design: .default))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(style.secondaryInk)
                            .lineSpacing(3)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                // Colophon footer
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(style.borderAccent.opacity(0.4))
                        .frame(width: 24, height: 1)
                    Text("DEYİŞ  ·  ANATOLIAN WISDOM")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(2.0)
                        .foregroundStyle(style.borderAccent.opacity(0.85))
                    Rectangle()
                        .fill(style.borderAccent.opacity(0.4))
                        .frame(width: 24, height: 1)
                }
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 44)
        }
        .frame(width: 540, height: 675)
        .clipped()
    }

    private var cornerFlourishes: some View {
        VStack {
            HStack {
                ManuscriptCornerOrnament()
                    .stroke(style.borderAccent.opacity(0.7), lineWidth: 1.3)
                    .frame(width: 22, height: 22)
                Spacer()
                ManuscriptCornerOrnament()
                    .stroke(style.borderAccent.opacity(0.7), lineWidth: 1.3)
                    .frame(width: 22, height: 22)
                    .rotationEffect(.degrees(90))
            }
            Spacer()
            HStack {
                ManuscriptCornerOrnament()
                    .stroke(style.borderAccent.opacity(0.7), lineWidth: 1.3)
                    .frame(width: 22, height: 22)
                    .rotationEffect(.degrees(270))
                Spacer()
                ManuscriptCornerOrnament()
                    .stroke(style.borderAccent.opacity(0.7), lineWidth: 1.3)
                    .frame(width: 22, height: 22)
                    .rotationEffect(.degrees(180))
            }
        }
    }
}

/// Cross-platform transferable PNG wrapper for native SwiftUI `ShareLink` export.
public struct PostcardImage: Transferable, Sendable {
    public let pngData: Data
    public let suggestedFilename: String

    public init(pngData: Data, suggestedFilename: String) {
        self.pngData = pngData
        self.suggestedFilename = suggestedFilename
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.pngData
        }
        .suggestedFileName { item in
            item.suggestedFilename
        }
    }
}

/// Cross-platform SwiftUI `ImageRenderer` -> PNG encoder backed by `ImageIO`.
public enum PostcardRenderer {
    /// Renders `saying` into a crisp 4:5 PNG postcard (`540×675` pt × `scale`, default `1080×1350` px).
    @MainActor
    public static func renderPNG(
        saying: Saying,
        style: PostcardStyle = .warmParchment,
        languageMode: LanguageDisplayMode = .bilingual,
        scale: CGFloat = 2.0
    ) -> Data? {
        let view = PostcardCanvasView(
            saying: saying,
            style: style,
            languageMode: languageMode
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = max(1.0, scale)
        renderer.proposedSize = ProposedViewSize(width: 540, height: 675)

        guard let cgImage = renderer.cgImage else {
            return nil
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return mutableData as Data
    }

    /// Convenience helper building a `PostcardImage` ready for SwiftUI `ShareLink`.
    @MainActor
    public static func renderPostcardImage(
        saying: Saying,
        style: PostcardStyle = .warmParchment,
        languageMode: LanguageDisplayMode = .bilingual,
        scale: CGFloat = 2.0
    ) -> PostcardImage? {
        guard let data = renderPNG(
            saying: saying,
            style: style,
            languageMode: languageMode,
            scale: scale
        ) else {
            return nil
        }
        return PostcardImage(pngData: data, suggestedFilename: "deyis-\(saying.slug).png")
    }
}
