import DeyisCore
import SwiftUI

/// **Keşfet (Discover)** — Home experience pairing the 3D-flippable *Günün Sözü* daily wisdom card,
/// mood quick-pills, and the tactile *Söz Çarkı* swipeable card deck.
public struct DiscoverView: View {
    @Bindable var store: DeyisStore
    @State private var isDailyFlipped = false
    @State private var deckDragOffset: CGSize = .zero
    @State private var selectedSayingForNavigation: Saying?

    public init(store: DeyisStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            AnatolianCanvasBackground(
                patternColor: store.activeMood.map(DeyisPalette.pigment(for:)) ?? DeyisPalette.iznikTurquoise,
                patternOpacity: 0.045
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    headerBanner

                    if let daily = store.dailySaying {
                        dailyWisdomSection(daily)
                    }

                    moodFilterRail

                    wisdomDeckSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 34)
            }
        }
        .navigationTitle("Keşfet")
        .deyisInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .automatic) {
                LanguageModeToolbarButton(store: store)
            }
        }
        .navigationDestination(item: $selectedSayingForNavigation) { saying in
            SayingDetailView(saying: saying, store: store)
        }
    }

    // MARK: - Editorial Header

    private var headerBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.languageMode == .english ? "ANATOLIAN ORAL WISDOM" : "ANADOLU SÖZ HAZİNESİ")
                    .font(DeyisTypography.kicker)
                    .tracking(1.4)
                    .foregroundStyle(DeyisPalette.iznikTurquoise)

                Text(store.languageMode == .english ? "Deyiş · Proverbs & Idioms" : "Deyiş · Atasözü & Deyim")
                    .font(DeyisTypography.sectionHeading)
                    .foregroundStyle(DeyisPalette.inkPrimary)
            }

            Spacer()

            if store.totalCorpusCount > 0 {
                PigmentBadge("\(store.totalCorpusCount) söz", pigment: DeyisPalette.saffronGold, symbolName: "books.vertical.fill")
                    .accessibilityLabel("\(store.totalCorpusCount) kayıtlı söz")
            }
        }
    }

    // MARK: - Günün Sözü (3D Perspective Flip Card)

    private func dailyWisdomSection(_ saying: Saying) -> some View {
        let pigment = DeyisPalette.pigment(for: saying.theme)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    store.languageMode == .english ? "Daily Wisdom" : "Günün Sözü",
                    systemImage: "sparkle"
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(DeyisPalette.saffronGold)

                Spacer()

                Button {
                    DeyisHaptics.lightTap()
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
                        isDailyFlipped.toggle()
                    }
                } label: {
                    Label(
                        isDailyFlipped
                            ? (store.languageMode == .english ? "Show Proverb" : "Ön Yüz")
                            : (store.languageMode == .english ? "Reveal Meaning" : "Anlamı Çevir"),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    .font(DeyisTypography.kicker)
                    .foregroundStyle(pigment)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isDailyFlipped ? "Günün sözünü ön yüzüne çevir" : "Günün sözünün anlamını görmek için kartı çevir")
                .accessibilityHint("Kartı üç boyutlu olarak ters çevirir.")
            }

            ZStack {
                dailyCardFront(saying: saying, pigment: pigment)
                    .opacity(isDailyFlipped ? 0.0 : 1.0)
                    .accessibilityHidden(isDailyFlipped)

                dailyCardBack(saying: saying, pigment: pigment)
                    .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                    .opacity(isDailyFlipped ? 1.0 : 0.0)
                    .accessibilityHidden(!isDailyFlipped)
            }
            .rotation3DEffect(
                .degrees(isDailyFlipped ? 180 : 0),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.45
            )
            .onTapGesture {
                DeyisHaptics.lightTap()
                withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
                    isDailyFlipped.toggle()
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func dailyCardFront(saying: Saying, pigment: Color) -> some View {
        VStack(spacing: 14) {
            HStack {
                PigmentBadge(
                    store.languageMode == .english ? saying.theme.titleEN : saying.theme.bilingualTitle,
                    pigment: pigment
                )
                Spacer()
                Button {
                    DeyisHaptics.lightTap()
                    store.toggleBookmark(saying)
                } label: {
                    Image(systemName: store.isBookmarked(saying) ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(store.isBookmarked(saying) ? DeyisPalette.saffronGold : DeyisPalette.inkMuted)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isBookmarked(saying) ? "Günün sözünü kayıttan çıkar" : "Günün sözünü kaydet")
            }

            IznikMedallion(theme: saying.theme, size: 68)

            Text("“\(saying.textTR)”")
                .font(DeyisTypography.proverbHero)
                .multilineTextAlignment(.center)
                .foregroundStyle(DeyisPalette.inkPrimary)
                .lineSpacing(4)

            if store.languageMode != .turkish {
                Text("Literally: “\(saying.literalEN)”")
                    .font(DeyisTypography.literalQuote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(DeyisPalette.inkSecondary)
                    .padding(.horizontal, 8)
            }

            AnatolianDivider(color: pigment)
                .padding(.horizontal, 16)
                .padding(.top, 2)

            HStack(spacing: 6) {
                Image(systemName: "hand.tap")
                    .font(.caption.weight(.semibold))
                Text(store.languageMode == .english ? "Tap card to reveal deeper meaning" : "Derin anlamı görmek için karta dokun")
                    .font(DeyisTypography.kicker)
            }
            .foregroundStyle(pigment)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(pigment.opacity(0.32), lineWidth: 1.2)
        )
        .shadow(color: pigment.opacity(0.08), radius: 16, x: 0, y: 8)
        .accessibilityLabel("Günün sözü: \(saying.textTR). Kelime anlamı: \(saying.literalEN).")
        .accessibilityHint("Anlamını görmek için karta dokunun.")
    }

    private func dailyCardBack(saying: Saying, pigment: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(store.languageMode == .english ? "FIGURATIVE MEANING" : "MECAZİ ANLAM & KÖKEN")
                    .font(DeyisTypography.kicker)
                    .tracking(1.2)
                    .foregroundStyle(pigment)
                Spacer()
                Text(saying.kind.titleTR)
                    .font(DeyisTypography.kicker)
                    .foregroundStyle(DeyisPalette.inkMuted)
            }

            if store.languageMode != .english {
                Text(saying.meaningTR)
                    .font(DeyisTypography.body)
                    .foregroundStyle(DeyisPalette.inkPrimary)
                    .lineSpacing(3)
            }

            if store.languageMode != .turkish {
                Text(saying.meaningEN)
                    .font(DeyisTypography.commentary)
                    .foregroundStyle(DeyisPalette.inkSecondary)
                    .lineSpacing(3)
            }

            let originPreview = store.languageMode == .english ? saying.originEN : saying.originTR
            if !originPreview.isEmpty {
                Text(originPreview)
                    .font(.footnote)
                    .foregroundStyle(DeyisPalette.inkMuted)
                    .lineLimit(3)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(DeyisPalette.recessedSurface)
                    )
            }

            HStack {
                Button {
                    DeyisHaptics.lightTap()
                    selectedSayingForNavigation = saying
                } label: {
                    Label(
                        store.languageMode == .english ? "Open Full Entry" : "Detayı Aç",
                        systemImage: "book.pages.fill"
                    )
                    .font(DeyisTypography.badge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule(style: .continuous).fill(pigment))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Günün sözünün tam detayını aç")

                Spacer()

                Text(store.languageMode == .english ? "Tap to flip back" : "Geri çevir")
                    .font(DeyisTypography.kicker)
                    .foregroundStyle(DeyisPalette.inkMuted)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(pigment.opacity(0.45), lineWidth: 1.4)
        )
        .shadow(color: pigment.opacity(0.1), radius: 16, x: 0, y: 8)
    }

    // MARK: - Mood Quick-Pills

    private var moodFilterRail: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(store.languageMode == .english ? "Wisdom for the Moment" : "Anın Ruhuna Göre")
                .font(DeyisTypography.sectionHeading)
                .foregroundStyle(DeyisPalette.inkPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    moodPill(
                        title: store.languageMode == .english ? "All Moods" : "Tümü",
                        symbol: "sparkles",
                        pigment: DeyisPalette.iznikTurquoise,
                        isSelected: store.activeMood == nil
                    ) {
                        DeyisHaptics.lightTap()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            store.selectMood(nil)
                            deckDragOffset = .zero
                        }
                    }

                    ForEach(SayingMood.allCases) { mood in
                        let title = store.languageMode == .english ? mood.titleEN : mood.titleTR
                        moodPill(
                            title: title,
                            symbol: mood.symbolName,
                            pigment: DeyisPalette.pigment(for: mood),
                            isSelected: store.activeMood == mood
                        ) {
                            DeyisHaptics.lightTap()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                store.selectMood(mood)
                                deckDragOffset = .zero
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func moodPill(
        title: String,
        symbol: String,
        pigment: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(DeyisTypography.badge)
            }
            .foregroundStyle(isSelected ? .white : DeyisPalette.inkPrimary)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? pigment : DeyisPalette.cardSurface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? pigment : DeyisPalette.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ruh hali filtresi: \(title)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Söz Çarkı (Interactive Swipe Deck)

    private var wisdomDeckSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.languageMode == .english ? "Söz Çarkı · Wisdom Deck" : "Söz Çarkı")
                        .font(DeyisTypography.sectionHeading)
                        .foregroundStyle(DeyisPalette.inkPrimary)
                    Text(store.languageMode == .english ? "Swipe a card or shuffle for fresh counsel" : "Kartı kaydır ya da karıştırıp yeni bir söz çek")
                        .font(.caption)
                        .foregroundStyle(DeyisPalette.inkMuted)
                }

                Spacer()

                Button {
                    DeyisHaptics.mediumTap()
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                        deckDragOffset = .zero
                        store.shuffleDeck()
                    }
                } label: {
                    Label(
                        store.languageMode == .english ? "Shuffle" : "Karıştır",
                        systemImage: "shuffle"
                    )
                    .font(DeyisTypography.badge)
                    .foregroundStyle(DeyisPalette.iznikTurquoise)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(DeyisPalette.iznikTurquoise.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Söz destesini karıştır")
                .accessibilityHint("Yeni rastgele atasözleri ve deyimler çeker.")
            }

            let visibleCards = Array(store.deck.prefix(3))
            if visibleCards.isEmpty {
                emptyDeckPlaceholder
            } else {
                ZStack {
                    ForEach(Array(visibleCards.enumerated().reversed()), id: \.element.id) { index, saying in
                        let isTop = index == 0
                        deckCardView(saying: saying, isTop: isTop)
                            .scaleEffect(1.0 - CGFloat(index) * 0.045)
                            .offset(
                                x: isTop ? deckDragOffset.width : 0,
                                y: isTop ? deckDragOffset.height * 0.18 : CGFloat(index) * 12
                            )
                            .rotationEffect(
                                isTop
                                    ? .degrees(Double(deckDragOffset.width) / 22.0)
                                    : .degrees(index == 1 ? -1.4 : 1.4)
                            )
                            .opacity(1.0 - Double(index) * 0.14)
                            .zIndex(Double(visibleCards.count - index))
                            .gesture(isTop ? deckSwipeGesture : nil)
                    }
                }
                .frame(height: 292)

                if let topCard = visibleCards.first {
                    deckControlsBar(for: topCard)
                }
            }
        }
    }

    private var deckSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                deckDragOffset = value.translation
            }
            .onEnded { value in
                let threshold: CGFloat = 100
                if abs(value.translation.width) > threshold {
                    let direction: CGFloat = value.translation.width > 0 ? 1 : -1
                    DeyisHaptics.lightTap()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        deckDragOffset = CGSize(width: direction * 420, height: 18)
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(180))
                        deckDragOffset = .zero
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                            store.advanceDeck()
                        }
                    }
                } else {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.72)) {
                        deckDragOffset = .zero
                    }
                }
            }
    }

    private func deckCardView(saying: Saying, isTop: Bool) -> some View {
        let pigment = DeyisPalette.pigment(for: saying.theme)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                IznikMedallion(theme: saying.theme, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.languageMode == .english ? saying.theme.titleEN : saying.theme.bilingualTitle)
                        .font(DeyisTypography.kicker)
                        .foregroundStyle(pigment)
                    Text(store.languageMode == .english ? saying.kind.titleEN : saying.kind.titleTR)
                        .font(.caption2)
                        .foregroundStyle(DeyisPalette.inkMuted)
                }
                Spacer()
                if store.isBookmarked(saying) {
                    Image(systemName: "bookmark.fill")
                        .font(.caption)
                        .foregroundStyle(DeyisPalette.saffronGold)
                }
            }

            Spacer(minLength: 4)

            Text("“\(saying.textTR)”")
                .font(DeyisTypography.proverbCard)
                .foregroundStyle(DeyisPalette.inkPrimary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if store.languageMode != .turkish {
                Text("Literally: \(saying.literalEN)")
                    .font(DeyisTypography.literalQuote)
                    .foregroundStyle(DeyisPalette.inkSecondary)
                    .lineLimit(2)
            }

            Text(store.languageMode == .english ? saying.meaningEN : saying.meaningTR)
                .font(DeyisTypography.commentary)
                .foregroundStyle(DeyisPalette.inkSecondary)
                .lineLimit(3)

            Spacer(minLength: 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 268, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    isTop && abs(deckDragOffset.width) > 30 ? pigment.opacity(0.6) : DeyisPalette.hairline,
                    lineWidth: 1.2
                )
        )
        .shadow(color: Color.black.opacity(isTop ? 0.08 : 0.04), radius: 14, x: 0, y: 6)
        .onTapGesture {
            if isTop {
                selectedSayingForNavigation = saying
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Söz kartı: \(saying.textTR). \(saying.meaningTR)")
        .accessibilityHint("Detayı açmak için dokunun, sonraki söz için kaydırın.")
    }

    private func deckControlsBar(for topCard: Saying) -> some View {
        HStack(spacing: 12) {
            Button {
                DeyisHaptics.lightTap()
                store.toggleBookmark(topCard)
            } label: {
                Label(
                    store.isBookmarked(topCard)
                        ? (store.languageMode == .english ? "Saved" : "Kayıtlı")
                        : (store.languageMode == .english ? "Save" : "Kaydet"),
                    systemImage: store.isBookmarked(topCard) ? "bookmark.fill" : "bookmark"
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(store.isBookmarked(topCard) ? DeyisPalette.saffronGold : DeyisPalette.inkPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DeyisPalette.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DeyisPalette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.isBookmarked(topCard) ? "Kartı kayıttan çıkar" : "Kartı defterime kaydet")

            Button {
                DeyisHaptics.lightTap()
                selectedSayingForNavigation = topCard
            } label: {
                Label(
                    store.languageMode == .english ? "Explore" : "İncele",
                    systemImage: "book.open.fill"
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(DeyisPalette.inkPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DeyisPalette.cardSurface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DeyisPalette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sözün detayını incele")

            Button {
                DeyisHaptics.lightTap()
                withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) {
                    store.advanceDeck()
                }
            } label: {
                Label(
                    store.languageMode == .english ? "Next" : "Sonraki",
                    systemImage: "arrow.right"
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DeyisPalette.iznikTurquoise))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sonraki söz kartına geç")
        }
    }

    private var emptyDeckPlaceholder: some View {
        VStack(spacing: 10) {
            IznikMedallion(theme: .bilgelik, size: 54)
            Text(store.languageMode == .english ? "No sayings matched this mood." : "Bu ruh haline uygun söz bulunamadı.")
                .font(DeyisTypography.commentary)
                .foregroundStyle(DeyisPalette.inkSecondary)
            Button {
                store.selectMood(nil)
            } label: {
                Text(store.languageMode == .english ? "Show All Sayings" : "Tüm Sözleri Göster")
                    .font(DeyisTypography.badge)
                    .foregroundStyle(DeyisPalette.iznikTurquoise)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(DeyisPalette.cardSurface))
    }
}
