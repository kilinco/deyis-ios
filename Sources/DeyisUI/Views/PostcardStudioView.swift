import DeyisCore
import SwiftUI

/// Live 4:5 Anatolian manuscript Postcard Studio with selectable ceramic finishes and native `ShareLink` PNG export.
public struct PostcardStudioView: View {
    public let saying: Saying

    @Environment(\.dismiss) private var dismiss
    @State private var selectedStyle: PostcardStyle = .warmParchment
    @State private var languageMode: LanguageDisplayMode
    @State private var renderedImage: PostcardImage?

    public init(saying: Saying, initialLanguageMode: LanguageDisplayMode = .bilingual) {
        self.saying = saying
        self._languageMode = State(initialValue: initialLanguageMode)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                AnatolianCanvasBackground(patternColor: DeyisPalette.saffronGold, patternOpacity: 0.04)

                ScrollView {
                    VStack(spacing: 20) {
                        previewFrame
                        styleSelector
                        languageSelector
                        shareActionBar
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle(languageMode == .english ? "Postcard Studio" : "Kartpostal Stüdyosu")
            .deyisInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(languageMode == .english ? "Close" : "Kapat") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                refreshRenderedPostcard()
            }
            .onChange(of: selectedStyle) { _, _ in
                refreshRenderedPostcard()
            }
            .onChange(of: languageMode) { _, _ in
                refreshRenderedPostcard()
            }
        }
    }

    // MARK: - Live Scaled 4:5 Preview

    private var previewFrame: some View {
        GeometryReader { proxy in
            let availableWidth = min(proxy.size.width, 340)
            let scaleFactor = availableWidth / 540.0

            PostcardCanvasView(
                saying: saying,
                style: selectedStyle,
                languageMode: languageMode
            )
            .scaleEffect(scaleFactor, anchor: .topLeading)
            .frame(width: availableWidth, height: 675 * scaleFactor, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 18, x: 0, y: 10)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 410)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kartpostal önizlemesi: \(saying.textTR), \(selectedStyle.titleTR) teması")
    }

    // MARK: - Ceramic Finish Selector

    private var styleSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(languageMode == .english ? "FINISH" : "ZEMİN & ÇİNİ TONU")
                .font(DeyisTypography.kicker)
                .tracking(1.1)
                .foregroundStyle(DeyisPalette.inkMuted)

            HStack(spacing: 10) {
                ForEach(PostcardStyle.allCases) { style in
                    let isSelected = selectedStyle == style
                    Button {
                        DeyisHaptics.lightTap()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedStyle = style
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(style.background)
                                .overlay(Circle().strokeBorder(style.borderAccent, lineWidth: 1.5))
                                .frame(width: 18, height: 18)

                            Text(languageMode == .english ? style.titleEN : style.titleTR)
                                .font(DeyisTypography.badge)
                                .foregroundStyle(DeyisPalette.inkPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(DeyisPalette.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isSelected ? DeyisPalette.iznikTurquoise : DeyisPalette.hairline,
                                    lineWidth: isSelected ? 2 : 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kartpostal teması: \(style.titleTR)")
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
        }
    }

    // MARK: - Language Selector

    private var languageSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(languageMode == .english ? "TEXT MODE" : "METİN GÖRÜNÜMÜ")
                .font(DeyisTypography.kicker)
                .tracking(1.1)
                .foregroundStyle(DeyisPalette.inkMuted)

            HStack(spacing: 8) {
                ForEach(LanguageDisplayMode.allCases) { mode in
                    let isSelected = languageMode == mode
                    Button {
                        DeyisHaptics.lightTap()
                        languageMode = mode
                    } label: {
                        Text(mode.shortLabel)
                            .font(DeyisTypography.badge)
                            .foregroundStyle(isSelected ? .white : DeyisPalette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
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
                    .accessibilityLabel("Kartpostal dili: \(mode.fullLabel)")
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
        }
    }

    // MARK: - Native ShareLink Export

    private var shareActionBar: some View {
        Group {
            if let renderedImage {
                ShareLink(
                    item: renderedImage,
                    subject: Text("Deyiş — \(saying.textTR)"),
                    message: Text("“\(saying.textTR)” — \(saying.meaningEN)"),
                    preview: SharePreview(
                        saying.textTR,
                        image: Image(systemName: "photo.artframe")
                    )
                ) {
                    Label(
                        languageMode == .english ? "Share PNG Postcard" : "Kartpostalı Paylaş (PNG)",
                        systemImage: "square.and.arrow.up"
                    )
                    .font(DeyisTypography.badge)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(DeyisPalette.iznikTurquoise)
                    )
                }
                .accessibilityLabel("Kartpostalı PNG olarak paylaş")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
        }
    }

    private func refreshRenderedPostcard() {
        renderedImage = PostcardRenderer.renderPostcardImage(
            saying: saying,
            style: selectedStyle,
            languageMode: languageMode,
            scale: 2.0
        )
    }
}
