import DeyisCore
import SwiftUI

/// Full-bleed Warm Parchment / Ottoman Indigo Night canvas accented with subtle Seljuk stars.
public struct AnatolianCanvasBackground: View {
    public var patternColor: Color
    public var patternOpacity: Double

    public init(
        patternColor: Color = DeyisPalette.iznikTurquoise,
        patternOpacity: Double = 0.042
    ) {
        self.patternColor = patternColor
        self.patternOpacity = patternOpacity
    }

    public var body: some View {
        ZStack {
            DeyisPalette.parchment
            SeljukStarPattern(
                color: patternColor,
                opacity: patternOpacity,
                tileSize: 78,
                lineWidth: 0.85
            )
        }
        .ignoresSafeArea()
    }
}

/// Compact toolbar pill cycling between `TR+EN`, `TR`, and `EN` display modes.
public struct LanguageModeToolbarButton: View {
    @Bindable var store: DeyisStore

    public init(store: DeyisStore) {
        self.store = store
    }

    public var body: some View {
        Button {
            DeyisHaptics.lightTap()
            withAnimation(.easeInOut(duration: 0.2)) {
                store.cycleLanguageMode()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                    .font(.caption2.weight(.semibold))
                Text(store.languageMode.shortLabel)
                    .font(DeyisTypography.kicker)
            }
            .foregroundStyle(DeyisPalette.iznikTurquoise)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(DeyisPalette.iznikTurquoise.opacity(0.12))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(DeyisPalette.iznikTurquoise.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dil görünümü: \(store.languageMode.fullLabel)")
        .accessibilityHint("Türkçe, İngilizce veya çift dilli görünüm arasında geçiş yapmak için dokunun.")
    }
}

/// Ceramic pigment pill badge used for themes, kinds, and metadata labels.
public struct PigmentBadge: View {
    public let text: String
    public let pigment: Color
    public var symbolName: String?

    public init(_ text: String, pigment: Color, symbolName: String? = nil) {
        self.text = text
        self.pigment = pigment
        self.symbolName = symbolName
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(DeyisTypography.kicker)
                .lineLimit(1)
        }
        .foregroundStyle(pigment)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(pigment.opacity(0.12))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(pigment.opacity(0.24), lineWidth: 0.8)
        )
    }
}

/// Editorial list card representing a saying across Search and Notebook screens.
public struct SayingRowCard: View {
    public let saying: Saying
    public let languageMode: LanguageDisplayMode
    public let isBookmarked: Bool
    public var onToggleBookmark: (() -> Void)?

    public init(
        saying: Saying,
        languageMode: LanguageDisplayMode,
        isBookmarked: Bool,
        onToggleBookmark: (() -> Void)? = nil
    ) {
        self.saying = saying
        self.languageMode = languageMode
        self.isBookmarked = isBookmarked
        self.onToggleBookmark = onToggleBookmark
    }

    public var body: some View {
        let pigment = DeyisPalette.pigment(for: saying.theme)

        HStack(alignment: .top, spacing: 14) {
            IznikMedallion(theme: saying.theme, size: 46)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    PigmentBadge(
                        languageMode == .english ? saying.theme.titleEN : saying.theme.titleTR,
                        pigment: pigment
                    )
                    Text(languageMode == .english ? saying.kind.titleEN : saying.kind.titleTR)
                        .font(DeyisTypography.kicker)
                        .foregroundStyle(DeyisPalette.inkMuted)
                    Spacer(minLength: 4)
                }

                Text(saying.textTR)
                    .font(DeyisTypography.proverbRow)
                    .foregroundStyle(DeyisPalette.inkPrimary)
                    .multilineTextAlignment(.leading)

                if languageMode != .turkish {
                    Text("“\(saying.literalEN)”")
                        .font(DeyisTypography.literalQuote)
                        .foregroundStyle(DeyisPalette.inkSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Text(primaryMeaning)
                    .font(DeyisTypography.commentary)
                    .foregroundStyle(DeyisPalette.inkSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            if let onToggleBookmark {
                Button {
                    DeyisHaptics.lightTap()
                    onToggleBookmark()
                } label: {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isBookmarked ? DeyisPalette.saffronGold : DeyisPalette.inkMuted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isBookmarked ? "Kayıttan çıkar" : "Defterime kaydet")
                .accessibilityHint("\(saying.textTR) sözünü yer imlerine ekler veya çıkarır.")
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 3)
        .accessibilityElement(children: .combine)
    }

    private var primaryMeaning: String {
        switch languageMode {
        case .bilingual:
            return saying.meaningTR
        case .turkish:
            return saying.meaningTR
        case .english:
            return saying.meaningEN
        }
    }
}
