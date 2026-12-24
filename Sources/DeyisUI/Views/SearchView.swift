import DeyisCore
import SwiftUI

/// **Ara (Search)** — Instant zero-latency FTS5 bilingual search with Turkish diacritic folding,
/// saying kind picker, and 8-theme İznik pigment filters.
public struct SearchView: View {
    @Bindable var store: DeyisStore

    private let sampleQueries = ["ağaç", "agac", "sabir", "lake", "friend", "goz"]

    public init(store: DeyisStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            AnatolianCanvasBackground(
                patternColor: store.selectedTheme.map(DeyisPalette.pigment(for:)) ?? DeyisPalette.ottomanLapis,
                patternOpacity: 0.038
            )

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    searchInputCard
                    kindSegmentedBar
                    themeFilterRail
                    resultsHeaderBar

                    if store.searchResults.isEmpty {
                        emptySearchCard
                    } else {
                        ForEach(store.searchResults) { saying in
                            NavigationLink(value: saying) {
                                SayingRowCard(
                                    saying: saying,
                                    languageMode: store.languageMode,
                                    isBookmarked: store.isBookmarked(saying),
                                    onToggleBookmark: {
                                        store.toggleBookmark(saying)
                                    }
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .navigationTitle("Ara")
        .deyisInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .automatic) {
                LanguageModeToolbarButton(store: store)
            }
        }
    }

    // MARK: - Instant Search Field

    private var searchInputCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DeyisPalette.iznikTurquoise)

            TextField(
                "Ara: ağaç, agac, patience, lake...",
                text: $store.searchQuery
            )
            .font(DeyisTypography.body)
            .foregroundStyle(DeyisPalette.inkPrimary)
            .autocorrectionDisabled()
            .accessibilityLabel("Atasözü ve deyim arama alanı")
            .accessibilityHint("Türkçe harf duyarlılığı olmadan veya İngilizce anahtar kelimeyle arama yapın.")

            if !store.searchQuery.isEmpty {
                Button {
                    DeyisHaptics.lightTap()
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DeyisPalette.inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Aramayı temizle")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1.1)
        )
    }

    // MARK: - Kind Filter

    private var kindSegmentedBar: some View {
        HStack(spacing: 8) {
            kindSegmentButton(
                title: store.languageMode == .english ? "All" : "Tümü",
                isSelected: store.selectedKind == nil
            ) {
                store.selectedKind = nil
            }
            ForEach(SayingKind.allCases) { kind in
                kindSegmentButton(
                    title: store.languageMode == .english ? kind.titleEN : kind.titleTR,
                    isSelected: store.selectedKind == kind
                ) {
                    store.selectedKind = kind
                }
            }
        }
    }

    private func kindSegmentButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            DeyisHaptics.lightTap()
            withAnimation(.easeInOut(duration: 0.18)) {
                action()
            }
        } label: {
            Text(title)
                .font(DeyisTypography.badge)
                .foregroundStyle(isSelected ? .white : DeyisPalette.inkPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? DeyisPalette.iznikTurquoise : DeyisPalette.cardSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isSelected ? DeyisPalette.iznikTurquoise : DeyisPalette.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tür filtresi: \(title)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - 8-Theme Pigment Rail

    private var themeFilterRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SayingTheme.allCases) { theme in
                    let pigment = DeyisPalette.pigment(for: theme)
                    let isSelected = store.selectedTheme == theme

                    Button {
                        DeyisHaptics.lightTap()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            store.selectedTheme = isSelected ? nil : theme
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isSelected ? .white : pigment)
                                .frame(width: 7, height: 7)
                            Text(store.languageMode == .english ? theme.titleEN : theme.titleTR)
                                .font(DeyisTypography.badge)
                        }
                        .foregroundStyle(isSelected ? .white : DeyisPalette.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? pigment : DeyisPalette.cardSurface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(isSelected ? pigment : pigment.opacity(0.3), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tema filtresi: \(theme.titleTR)")
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Result Count & Reset

    private var resultsHeaderBar: some View {
        HStack {
            Text(
                store.languageMode == .english
                    ? "\(store.searchResults.count) sayings"
                    : "\(store.searchResults.count) söz bulundu"
            )
            .font(DeyisTypography.kicker)
            .foregroundStyle(DeyisPalette.inkMuted)

            Spacer()

            if hasActiveFilters {
                Button {
                    DeyisHaptics.lightTap()
                    store.clearSearchFilters()
                } label: {
                    Text(store.languageMode == .english ? "Reset Filters" : "Filtreleri Temizle")
                        .font(DeyisTypography.kicker)
                        .foregroundStyle(DeyisPalette.pomegranate)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Arama ve filtreleri sıfırla")
            }
        }
        .padding(.top, 2)
    }

    private var hasActiveFilters: Bool {
        !store.searchQuery.isEmpty || store.selectedTheme != nil || store.selectedKind != nil
    }

    // MARK: - Empty Search State

    private var emptySearchCard: some View {
        VStack(spacing: 14) {
            IznikMedallion(theme: store.selectedTheme ?? .bilgelik, size: 58)

            Text(store.languageMode == .english ? "No matching sayings yet" : "Eşleşen bir söz bulunamadı")
                .font(DeyisTypography.sectionHeading)
                .foregroundStyle(DeyisPalette.inkPrimary)

            Text(
                store.languageMode == .english
                    ? "Try a Turkish root (even without accents) or an English keyword:"
                    : "Türkçe veya İngilizce bir anahtar kelime deneyebilirsiniz:"
            )
            .font(DeyisTypography.commentary)
            .foregroundStyle(DeyisPalette.inkSecondary)
            .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                ForEach(sampleQueries.prefix(4), id: \.self) { query in
                    Button {
                        DeyisHaptics.lightTap()
                        store.selectedTheme = nil
                        store.selectedKind = nil
                        store.searchQuery = query
                    } label: {
                        Text(query)
                            .font(DeyisTypography.badge)
                            .foregroundStyle(DeyisPalette.iznikTurquoise)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(DeyisPalette.iznikTurquoise.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
        )
    }
}
