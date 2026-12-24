import DeyisCore
import SwiftUI

/// Full Anatolian manuscript detail view showcasing Turkish original, Literal-vs-Figurative contrast,
/// bilingual explanations, cultural origin, usage example, related sayings graph, and Postcard Studio.
public struct SayingDetailView: View {
    public let saying: Saying
    @Bindable var store: DeyisStore

    @State private var isPostcardSheetPresented = false

    public init(saying: Saying, store: DeyisStore) {
        self.saying = saying
        self.store = store
    }

    public var body: some View {
        let pigment = DeyisPalette.pigment(for: saying.theme)
        let related = store.relatedSayings(for: saying)

        ZStack {
            AnatolianCanvasBackground(patternColor: pigment, patternOpacity: 0.045)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroHeader(pigment: pigment)
                    literalVsFigurativeCard(pigment: pigment)

                    if !saying.originTR.isEmpty || !saying.originEN.isEmpty {
                        culturalOriginCard(pigment: pigment)
                    }

                    if !saying.exampleTR.isEmpty || !saying.exampleEN.isEmpty {
                        usageExampleCard(pigment: pigment)
                    }

                    postcardStudioCTA(pigment: pigment)

                    if !related.isEmpty {
                        relatedSayingsSection(related: related, pigment: pigment)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 36)
            }
        }
        .navigationTitle(store.languageMode == .english ? saying.theme.titleEN : saying.theme.titleTR)
        .deyisInlineNavigationTitle()
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                LanguageModeToolbarButton(store: store)

                Button {
                    DeyisHaptics.lightTap()
                    store.toggleBookmark(saying)
                } label: {
                    Image(systemName: store.isBookmarked(saying) ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(store.isBookmarked(saying) ? DeyisPalette.saffronGold : DeyisPalette.inkPrimary)
                }
                .accessibilityLabel(store.isBookmarked(saying) ? "Kayıttan çıkar" : "Defterime kaydet")

                Button {
                    DeyisHaptics.lightTap()
                    isPostcardSheetPresented = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(pigment)
                }
                .accessibilityLabel("Kartpostal oluştur ve paylaş")
            }
        }
        .sheet(isPresented: $isPostcardSheetPresented) {
            PostcardStudioView(saying: saying, initialLanguageMode: store.languageMode)
        }
        .task(id: saying.id) {
            store.markViewed(saying)
        }
    }

    // MARK: - Hero Manuscript Header

    private func heroHeader(pigment: Color) -> some View {
        VStack(spacing: 14) {
            IznikMedallion(theme: saying.theme, size: 80)

            HStack(spacing: 8) {
                PigmentBadge(saying.theme.bilingualTitle, pigment: pigment, symbolName: saying.theme.symbolName)
                PigmentBadge(saying.kind.bilingualTitle, pigment: DeyisPalette.inkSecondary)
            }

            Text("“\(saying.textTR)”")
                .font(DeyisTypography.proverbHero)
                .multilineTextAlignment(.center)
                .foregroundStyle(DeyisPalette.inkPrimary)
                .lineSpacing(5)
                .padding(.top, 4)

            if !saying.moods.isEmpty {
                HStack(spacing: 6) {
                    ForEach(saying.moods.prefix(3)) { mood in
                        Text(store.languageMode == .english ? mood.titleEN : mood.titleTR)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(DeyisPalette.inkMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(DeyisPalette.recessedSurface)
                            )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(pigment.opacity(0.32), lineWidth: 1.2)
        )
    }

    // MARK: - Literal vs Figurative Dual Card

    private func literalVsFigurativeCard(pigment: Color) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(store.languageMode == .turkish ? "KELİME KELİME (İNGİLİZCE)" : "WORD-FOR-WORD · LITERALLY")
                    .font(DeyisTypography.kicker)
                    .tracking(1.1)
                    .foregroundStyle(DeyisPalette.saffronGold)

                Text("“\(saying.literalEN)”")
                    .font(.system(.title3, design: .serif).italic())
                    .foregroundStyle(DeyisPalette.inkPrimary)
                    .lineSpacing(3)
            }

            AnatolianDivider(color: pigment)

            VStack(alignment: .leading, spacing: 12) {
                if store.languageMode != .english {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ANLAMI (TÜRKÇE)")
                            .font(DeyisTypography.kicker)
                            .tracking(1.1)
                            .foregroundStyle(pigment)

                        Text(saying.meaningTR)
                            .font(DeyisTypography.body)
                            .foregroundStyle(DeyisPalette.inkPrimary)
                            .lineSpacing(4)
                    }
                }

                if store.languageMode != .turkish {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("FIGURATIVE MEANING (ENGLISH)")
                            .font(DeyisTypography.kicker)
                            .tracking(1.1)
                            .foregroundStyle(pigment)

                        Text(saying.meaningEN)
                            .font(DeyisTypography.body)
                            .foregroundStyle(DeyisPalette.inkSecondary)
                            .lineSpacing(4)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
        )
    }

    // MARK: - Cultural Origin

    private func culturalOriginCard(pigment: Color) -> some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(DeyisPalette.saffronGold)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 10) {
                Label(
                    store.languageMode == .english ? "Cultural Origin & Imagery" : "Kökeni & Bağlamı",
                    systemImage: "scroll.fill"
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(DeyisPalette.saffronGold)

                if store.languageMode != .english && !saying.originTR.isEmpty {
                    Text(saying.originTR)
                        .font(DeyisTypography.commentary)
                        .foregroundStyle(DeyisPalette.inkPrimary)
                        .lineSpacing(3)
                }

                if store.languageMode != .turkish && !saying.originEN.isEmpty {
                    Text(saying.originEN)
                        .font(DeyisTypography.commentary)
                        .foregroundStyle(DeyisPalette.inkSecondary)
                        .lineSpacing(3)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(DeyisPalette.recessedSurface.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(pigment.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Usage Example

    private func usageExampleCard(pigment: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                store.languageMode == .english ? "In Everyday Speech" : "Örnek Kullanım",
                systemImage: "quote.bubble.fill"
            )
            .font(DeyisTypography.badge)
            .foregroundStyle(pigment)

            if !saying.exampleTR.isEmpty {
                Text("“\(saying.exampleTR)”")
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(DeyisPalette.inkPrimary)
                    .lineSpacing(3)
            }

            if store.languageMode != .turkish && !saying.exampleEN.isEmpty {
                Text(saying.exampleEN)
                    .font(DeyisTypography.commentary)
                    .foregroundStyle(DeyisPalette.inkSecondary)
                    .lineSpacing(3)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
        )
    }

    // MARK: - Postcard Studio Button

    private func postcardStudioCTA(pigment: Color) -> some View {
        Button {
            DeyisHaptics.mediumTap()
            isPostcardSheetPresented = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "photo.artframe")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.18)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(store.languageMode == .english ? "Create Postcard" : "Kartpostal Oluştur")
                        .font(DeyisTypography.badge)
                        .foregroundStyle(.white)
                    Text(
                        store.languageMode == .english
                            ? "Export a framed İznik keepsake card"
                            : "İznik çerçeveli paylaşılabilir söz kartı hazırla"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.86))
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [pigment, pigment.opacity(0.82)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .shadow(color: pigment.opacity(0.24), radius: 12, x: 0, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Kartpostal stüdyosunu aç")
        .accessibilityHint("Bu sözden paylaşılabilir bir İznik kartpostalı oluşturur.")
    }

    // MARK: - Related Sayings Graph

    private func relatedSayingsSection(related: [Saying], pigment: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(store.languageMode == .english ? "Related Wisdom" : "İlgili Sözler")
                .font(DeyisTypography.sectionHeading)
                .foregroundStyle(DeyisPalette.inkPrimary)

            VStack(spacing: 10) {
                ForEach(related) { item in
                    NavigationLink(value: item) {
                        HStack(spacing: 12) {
                            IznikMedallion(theme: item.theme, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.textTR)
                                    .font(DeyisTypography.proverbRow)
                                    .foregroundStyle(DeyisPalette.inkPrimary)
                                    .multilineTextAlignment(.leading)
                                Text(store.languageMode == .english ? item.meaningEN : item.meaningTR)
                                    .font(.caption)
                                    .foregroundStyle(DeyisPalette.inkSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(pigment)
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(DeyisPalette.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
