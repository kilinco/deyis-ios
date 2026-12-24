import CoreGraphics
import CoreText
import DeyisCore
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

#if canImport(Metal)
import Metal
#endif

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

    internal var backgroundHex: UInt32 {
        switch self {
        case .warmParchment: return 0xF7F1E3
        case .ottomanIndigo: return 0x141928
        case .terracottaClay: return 0x331B17
        }
    }

    internal var innerFrameHex: UInt32 {
        switch self {
        case .warmParchment: return 0xFFFDF7
        case .ottomanIndigo: return 0x1C2236
        case .terracottaClay: return 0x41221D
        }
    }

    internal var primaryInkHex: UInt32 {
        switch self {
        case .warmParchment: return 0x1C1917
        case .ottomanIndigo: return 0xF4EFE4
        case .terracottaClay: return 0xFBF3E8
        }
    }

    internal var secondaryInkHex: UInt32 {
        switch self {
        case .warmParchment: return 0x575049
        case .ottomanIndigo: return 0xB8B2A6
        case .terracottaClay: return 0xDFC4B7
        }
    }

    internal var borderAccentHex: UInt32 {
        switch self {
        case .warmParchment: return 0xC4841D
        case .ottomanIndigo: return 0xE6AE4C
        case .terracottaClay: return 0xE89B6C
        }
    }

    internal var patternHex: UInt32 {
        switch self {
        case .warmParchment: return 0x0D7C7A
        case .ottomanIndigo: return 0x5C85D6
        case .terracottaClay: return 0xE89B6C
        }
    }

    public var background: Color { DeyisPalette.hex(backgroundHex) }
    public var innerFrame: Color { DeyisPalette.hex(innerFrameHex) }
    public var primaryInk: Color { DeyisPalette.hex(primaryInkHex) }
    public var secondaryInk: Color { DeyisPalette.hex(secondaryInkHex) }
    public var borderAccent: Color { DeyisPalette.hex(borderAccentHex) }
    public var patternColor: Color { DeyisPalette.hex(patternHex) }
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

/// Cross-platform postcard PNG renderer backed by SwiftUI `ImageRenderer` on Metal GPUs
/// with a pure-CoreGraphics + CoreText 4:5 fallback for headless environments without Metal.
public enum PostcardRenderer {
    private static let cardWidth: CGFloat = 540
    private static let cardHeight: CGFloat = 675

    /// Returns `true` when a hardware Metal GPU capable of running SwiftUI `ImageRenderer` shaders is available.
    public static var isMetalRenderingAvailable: Bool {
        #if canImport(Metal)
        guard let device = MTLCreateSystemDefaultDevice() else {
            return false
        }
        #if os(macOS)
        if device.isHeadless {
            return false
        }
        if !device.supportsFamily(.mac2) && !device.supportsFamily(.apple5) {
            return false
        }
        #if arch(x86_64)
        if ProcessInfo.processInfo.environment["CI"] != nil {
            return false
        }
        #endif
        #endif
        #if os(macOS) || targetEnvironment(simulator)
        let lowerName = device.name.lowercased()
        if lowerName.contains("paravirtual")
            || lowerName.contains("vmware")
            || lowerName.contains("virtual")
            || lowerName.contains("software")
        {
            return false
        }
        if device.registryID == 0 {
            return false
        }
        #endif
        return true
        #else
        return false
        #endif
    }

    /// Renders `saying` into a crisp 4:5 PNG postcard (`540×675` pt × `scale`, default `1080×1350` px).
    ///
    /// Automatically uses SwiftUI `ImageRenderer` when a Metal GPU is present and falls back
    /// seamlessly to `renderCoreGraphicsImage(saying:style:languageMode:scale:)` on headless VMs.
    @MainActor
    public static func renderPNG(
        saying: Saying,
        style: PostcardStyle = .warmParchment,
        languageMode: LanguageDisplayMode = .bilingual,
        scale: CGFloat = 2.0
    ) -> Data? {
        let clampedScale = max(1.0, scale)

        if isMetalRenderingAvailable {
            let view = PostcardCanvasView(
                saying: saying,
                style: style,
                languageMode: languageMode
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = clampedScale
            renderer.proposedSize = ProposedViewSize(width: cardWidth, height: cardHeight)

            if let cgImage = renderer.cgImage, let encoded = encodePNG(cgImage) {
                return encoded
            }
        }

        return renderCoreGraphicsPNG(
            saying: saying,
            style: style,
            languageMode: languageMode,
            scale: clampedScale
        )
    }

    /// Renders a genuine framed 4:5 Anatolian postcard using pure CoreGraphics & CoreText (no Metal GPU required).
    public static func renderCoreGraphicsPNG(
        saying: Saying,
        style: PostcardStyle = .warmParchment,
        languageMode: LanguageDisplayMode = .bilingual,
        scale: CGFloat = 2.0
    ) -> Data? {
        guard let cgImage = renderCoreGraphicsImage(
            saying: saying,
            style: style,
            languageMode: languageMode,
            scale: scale
        ) else {
            return nil
        }
        return encodePNG(cgImage)
    }

    /// Renders a 4:5 framed Anatolian postcard into a `CGImage` using pure CPU CoreGraphics & CoreText.
    public static func renderCoreGraphicsImage(
        saying: Saying,
        style: PostcardStyle = .warmParchment,
        languageMode: LanguageDisplayMode = .bilingual,
        scale: CGFloat = 2.0
    ) -> CGImage? {
        let clampedScale = max(1.0, scale)
        let pixelWidth = Int((cardWidth * clampedScale).rounded())
        let pixelHeight = Int((cardHeight * clampedScale).rounded())
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.scaleBy(x: clampedScale, y: clampedScale)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)

        let bgColor = cgColor(style.backgroundHex, alpha: 1.0, colorSpace: colorSpace)
        let frameFill = cgColor(style.innerFrameHex, alpha: 0.92, colorSpace: colorSpace)
        let accentColor = cgColor(style.borderAccentHex, alpha: 1.0, colorSpace: colorSpace)
        let accentBorder = cgColor(style.borderAccentHex, alpha: 0.45, colorSpace: colorSpace)
        let primaryInk = cgColor(style.primaryInkHex, alpha: 1.0, colorSpace: colorSpace)
        let secondaryInk = cgColor(style.secondaryInkHex, alpha: 1.0, colorSpace: colorSpace)
        let patternAlpha: CGFloat = style == .warmParchment ? 0.06 : 0.095
        let patternColor = cgColor(style.patternHex, alpha: patternAlpha, colorSpace: colorSpace)

        // 1. Parchment / Indigo / Terracotta background
        context.setFillColor(bgColor)
        context.fill(CGRect(x: 0, y: 0, width: cardWidth, height: cardHeight))

        // 2. Procedural 8-pointed Seljuk star tessellation
        drawSeljukPattern(in: context, strokeColor: patternColor)

        // 3. Double-ruled inner manuscript frame
        let innerRect = CGRect(x: 22, y: 22, width: cardWidth - 44, height: cardHeight - 44)
        let innerPath = CGPath(roundedRect: innerRect, cornerWidth: 20, cornerHeight: 20, transform: nil)
        context.addPath(innerPath)
        context.setFillColor(frameFill)
        context.fillPath()
        context.addPath(innerPath)
        context.setStrokeColor(accentBorder)
        context.setLineWidth(1.2)
        context.strokePath()

        // 4. Four geometric manuscript corner ornaments
        drawCornerFlourishes(in: context, inset: 32, size: 22, color: cgColor(style.borderAccentHex, alpha: 0.7, colorSpace: colorSpace))

        // 5. Kicker (top-to-bottom layout using yFromTop conversion into bottom-left CoreGraphics coords)
        let kickerText = "\(saying.kind.titleTR.uppercased())  ·  \(saying.theme.titleTR.uppercased())"
        let kickerFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 11, nil)
        drawCenteredText(
            kickerText,
            in: context,
            rect: CGRect(x: 44, y: cardHeight - 66, width: cardWidth - 88, height: 22),
            font: kickerFont,
            color: accentColor
        )

        // 6. Centered procedural 8-point İznik rosette medallion
        drawIznikMedallion(
            in: context,
            center: CGPoint(x: cardWidth / 2, y: cardHeight - 116),
            radius: 30,
            accentHex: style.borderAccentHex,
            colorSpace: colorSpace
        )

        // 7. Turkish proverb in serif display font
        let proverbFont = CTFontCreateWithName("Georgia-Bold" as CFString, 26, nil)
        let proverbHeight = drawCenteredText(
            "“\(saying.textTR)”",
            in: context,
            rect: CGRect(x: 44, y: cardHeight - 285, width: cardWidth - 88, height: 120),
            font: proverbFont,
            color: primaryInk
        )

        // 8. Vivid literal English translation
        let literalTopY = 165 + min(115, proverbHeight) + 14
        let literalFont = CTFontCreateWithName("Georgia-Italic" as CFString, 14, nil)
        let literalHeight = drawCenteredText(
            "Literally: “\(saying.literalEN)”",
            in: context,
            rect: CGRect(x: 52, y: cardHeight - (literalTopY + 58), width: cardWidth - 104, height: 58),
            font: literalFont,
            color: secondaryInk
        )

        // 9. Anatolian lozenge hairline divider
        let dividerY = cardHeight - (literalTopY + min(52, literalHeight) + 22)
        drawAnatolianDivider(in: context, centerY: dividerY, color: accentColor)

        // 10. Bilingual / Turkish / English meaning block
        let bodyFont = CTFontCreateWithName("HelveticaNeue" as CFString, 14.5, nil)
        var meaningCursorY = dividerY - 18
        if languageMode != .english {
            let used = drawCenteredText(
                saying.meaningTR,
                in: context,
                rect: CGRect(x: 48, y: max(92, meaningCursorY - 105), width: cardWidth - 96, height: 105),
                font: bodyFont,
                color: primaryInk
            )
            meaningCursorY -= (min(96, used) + 12)
        }
        if languageMode != .turkish {
            let enFont = CTFontCreateWithName("HelveticaNeue" as CFString, 13.5, nil)
            drawCenteredText(
                saying.meaningEN,
                in: context,
                rect: CGRect(x: 48, y: max(76, meaningCursorY - 105), width: cardWidth - 96, height: 105),
                font: enFont,
                color: secondaryInk
            )
        }

        // 11. Colophon footer
        let colophonY: CGFloat = 46
        context.setStrokeColor(cgColor(style.borderAccentHex, alpha: 0.4, colorSpace: colorSpace))
        context.setLineWidth(1.0)
        context.move(to: CGPoint(x: 132, y: colophonY + 6))
        context.addLine(to: CGPoint(x: 158, y: colophonY + 6))
        context.move(to: CGPoint(x: cardWidth - 158, y: colophonY + 6))
        context.addLine(to: CGPoint(x: cardWidth - 132, y: colophonY + 6))
        context.strokePath()

        let colophonFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 10, nil)
        drawCenteredText(
            "DEYİŞ  ·  ANATOLIAN WISDOM",
            in: context,
            rect: CGRect(x: 162, y: colophonY - 2, width: cardWidth - 324, height: 18),
            font: colophonFont,
            color: cgColor(style.borderAccentHex, alpha: 0.85, colorSpace: colorSpace)
        )

        return context.makeImage()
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

    // MARK: - Private Encoding & CoreGraphics Primitives

    private static func encodePNG(_ cgImage: CGImage) -> Data? {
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

    private static func cgColor(_ hex: UInt32, alpha: CGFloat, colorSpace: CGColorSpace) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return CGColor(colorSpace: colorSpace, components: [r, g, b, alpha]) ?? CGColor(gray: 0.5, alpha: alpha)
    }

    private static func drawSeljukPattern(in context: CGContext, strokeColor: CGColor) {
        let step: CGFloat = 64
        let radius = step * 0.34
        let cols = Int(ceil(cardWidth / step)) + 2
        let rows = Int(ceil(cardHeight / step)) + 2

        context.saveGState()
        context.setStrokeColor(strokeColor)
        context.setLineWidth(0.9)

        for row in -1...rows {
            for col in -1...cols {
                let cx = CGFloat(col) * step + (row.isMultiple(of: 2) ? 0 : step * 0.5)
                let cy = CGFloat(row) * step * 0.866
                addPolygon(in: context, center: CGPoint(x: cx, y: cy), sides: 4, radius: radius, rotation: .pi / 4)
                addPolygon(in: context, center: CGPoint(x: cx, y: cy), sides: 4, radius: radius, rotation: 0)
            }
        }
        context.strokePath()
        context.restoreGState()
    }

    private static func drawCornerFlourishes(in context: CGContext, inset: CGFloat, size: CGFloat, color: CGColor) {
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: inset, y: cardHeight - inset), 1, -1),
            (CGPoint(x: cardWidth - inset, y: cardHeight - inset), -1, -1),
            (CGPoint(x: inset, y: inset), 1, 1),
            (CGPoint(x: cardWidth - inset, y: inset), -1, 1),
        ]

        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(1.3)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for (origin, sx, sy) in corners {
            context.move(to: CGPoint(x: origin.x, y: origin.y + sy * size))
            context.addLine(to: origin)
            context.addLine(to: CGPoint(x: origin.x + sx * size, y: origin.y))

            context.move(to: CGPoint(x: origin.x + sx * size * 0.26, y: origin.y + sy * size * 0.65))
            context.addLine(to: CGPoint(x: origin.x + sx * size * 0.26, y: origin.y + sy * size * 0.26))
            context.addLine(to: CGPoint(x: origin.x + sx * size * 0.65, y: origin.y + sy * size * 0.26))
        }
        context.strokePath()
        context.restoreGState()
    }

    private static func drawIznikMedallion(
        in context: CGContext,
        center: CGPoint,
        radius: CGFloat,
        accentHex: UInt32,
        colorSpace: CGColorSpace
    ) {
        context.saveGState()
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(cgColor(accentHex, alpha: 0.12, colorSpace: colorSpace))
        context.fillEllipse(in: disc)
        context.setStrokeColor(cgColor(accentHex, alpha: 0.35, colorSpace: colorSpace))
        context.setLineWidth(1.1)
        context.strokeEllipse(in: disc)

        let starR = radius * 0.78
        context.setStrokeColor(cgColor(accentHex, alpha: 1.0, colorSpace: colorSpace))
        context.setLineWidth(1.4)
        addPolygon(in: context, center: center, sides: 4, radius: starR, rotation: .pi / 4)
        addPolygon(in: context, center: center, sides: 4, radius: starR, rotation: 0)
        context.strokePath()

        let inner = CGRect(x: center.x - radius * 0.16, y: center.y - radius * 0.16, width: radius * 0.32, height: radius * 0.32)
        context.setFillColor(cgColor(accentHex, alpha: 1.0, colorSpace: colorSpace))
        context.fillEllipse(in: inner)
        context.restoreGState()
    }

    private static func drawAnatolianDivider(in context: CGContext, centerY: CGFloat, color: CGColor) {
        context.saveGState()
        context.setStrokeColor(color)
        context.setAlpha(0.45)
        context.setLineWidth(1.0)
        context.move(to: CGPoint(x: 68, y: centerY))
        context.addLine(to: CGPoint(x: cardWidth / 2 - 20, y: centerY))
        context.move(to: CGPoint(x: cardWidth / 2 + 20, y: centerY))
        context.addLine(to: CGPoint(x: cardWidth - 68, y: centerY))
        context.strokePath()

        context.setAlpha(1.0)
        context.setFillColor(color)
        addPolygon(in: context, center: CGPoint(x: cardWidth / 2, y: centerY), sides: 4, radius: 5, rotation: 0)
        context.fillPath()
        context.restoreGState()
    }

    private static func addPolygon(
        in context: CGContext,
        center: CGPoint,
        sides: Int,
        radius: CGFloat,
        rotation: CGFloat
    ) {
        for index in 0..<sides {
            let angle = rotation + (CGFloat(index) / CGFloat(sides)) * (.pi * 2)
            let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if index == 0 {
                context.move(to: point)
            } else {
                context.addLine(to: point)
            }
        }
        context.closePath()
    }

    @discardableResult
    private static func drawCenteredText(
        _ text: String,
        in context: CGContext,
        rect: CGRect,
        font: CTFont,
        color: CGColor
    ) -> CGFloat {
        var alignment = CTTextAlignment.center
        var lineSpacing: CGFloat = 3.5
        let paragraphStyle = withUnsafePointer(to: &alignment) { alignPtr in
            withUnsafePointer(to: &lineSpacing) { spacingPtr in
                let settings = [
                    CTParagraphStyleSetting(
                        spec: .alignment,
                        valueSize: MemoryLayout<CTTextAlignment>.size,
                        value: alignPtr
                    ),
                    CTParagraphStyleSetting(
                        spec: .lineSpacingAdjustment,
                        valueSize: MemoryLayout<CGFloat>.size,
                        value: spacingPtr
                    ),
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let suggestedSize = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: rect.width, height: rect.height),
            nil
        )
        let framePath = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), framePath, nil)

        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()

        return suggestedSize.height
    }
}
