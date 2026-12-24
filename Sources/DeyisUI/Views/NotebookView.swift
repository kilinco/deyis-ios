import DeyisCore
import SwiftUI

/// **Defterim (My Notebook)** — Personal collection of bookmarked sayings and recently explored entries.
public struct NotebookView: View {
    public enum NotebookSection: String, CaseIterable, Sendable, Identifiable {
        case saved
        case recent

        public var id: String { rawValue }
    }

    @Bindable var store: DeyisStore
    @State private var activeSection: NotebookSection = .saved

    public init(store: DeyisStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            AnatolianCanvasBackground(patternColor: DeyisPalette.pomegranate, patternOpacity: 0.036)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    sectionPicker

                    switch activeSection {
                    case .saved:
                        if store.bookmarkedSayings.isEmpty {
                            emptyNotebookCard(isSavedTab: true)
                        } else {
                            ForEach(store.bookmarkedSayings) { saying in
                                NavigationLink(value: saying) {
                                    SayingRowCard(
                                        saying: saying,
                                        languageMode: store.languageMode,
                                        isBookmarked: true,
                                        onToggleBookmark: {
                                            store.toggleBookmark(saying)
                                        }
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                    case .recent:
                        if store.recentSayings.isEmpty {
                            emptyNotebookCard(isSavedTab: false)
                        } else {
                            ForEach(store.recentSayings) { saying in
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
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Defterim")
        .deyisInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .automatic) {
                LanguageModeToolbarButton(store: store)
            }
        }
    }

    // MARK: - Segmented Switcher

    private var sectionPicker: some View {
        HStack(spacing: 10) {
            sectionButton(
                section: .saved,
                title: store.languageMode == .english ? "Saved" : "Kaydedilenler",
                count: store.bookmarkedSayings.count,
                symbol: "bookmark.fill",
                pigment: DeyisPalette.saffronGold
            )

            sectionButton(
                section: .recent,
                title: store.languageMode == .english ? "Recent" : "Son Bakılanlar",
                count: store.recentSayings.count,
                symbol: "clock.fill",
                pigment: DeyisPalette.ottomanLapis
            )
        }
    }

    private func sectionButton(
        section: NotebookSection,
        title: String,
        count: Int,
        symbol: String,
        pigment: Color
    ) -> some View {
        let isSelected = activeSection == section

        return Button {
            DeyisHaptics.lightTap()
            withAnimation(.easeInOut(duration: 0.18)) {
                activeSection = section
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(DeyisTypography.badge)
                Text("\(count)")
                    .font(DeyisTypography.kicker)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(isSelected ? Color.white.opacity(0.24) : pigment.opacity(0.14))
                    )
            }
            .foregroundStyle(isSelected ? .white : DeyisPalette.inkPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? pigment : DeyisPalette.cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? pigment : DeyisPalette.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count) söz")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Warm Empty State

    private func emptyNotebookCard(isSavedTab: Bool) -> some View {
        VStack(spacing: 14) {
            IznikMedallion(theme: isSavedTab ? .gonul : .zaman, size: 64)

            Text(
                isSavedTab
                    ? (store.languageMode == .english ? "Your notebook awaits its first proverb" : "Defterin henüz boş")
                    : (store.languageMode == .english ? "No recently explored sayings yet" : "Henüz incelediğin bir söz yok")
            )
            .font(DeyisTypography.sectionHeading)
            .multilineTextAlignment(.center)
            .foregroundStyle(DeyisPalette.inkPrimary)

            Text(
                isSavedTab
                    ? (store.languageMode == .english
                        ? "Tap the bookmark icon on any saying to keep your favorite Anatolian wisdom close at hand."
                        : "Beğendiğin atasözlerini ve deyimleri yer imiyle kaydedip dilediğin an yeniden okuyabilirsin.")
                    : (store.languageMode == .english
                        ? "Open any saying card from Discover or Search to build your personal reading trail."
                        : "Keşfet veya Ara sekmesinden açtığın her söz burada kronolojik olarak saklanır.")
            )
            .font(DeyisTypography.commentary)
            .multilineTextAlignment(.center)
            .foregroundStyle(DeyisPalette.inkSecondary)

            Button {
                DeyisHaptics.lightTap()
                store.selectedTab = .discover
            } label: {
                Label(
                    store.languageMode == .english ? "Explore Wisdom" : "Keşfet’e Dön",
                    systemImage: "sparkles"
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Capsule(style: .continuous).fill(DeyisPalette.iznikTurquoise))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityLabel("Keşfet sekmesine git")
        }
        .frame(maxWidth: .infinity)
        .padding(26)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
        )
    }
}
