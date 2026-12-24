import DeyisCore
import SwiftUI

/// **Anlam Avı (Meaning Hunt)** — Interactive 3-choice proverb meaning quiz with streak flame,
/// best streak & accuracy tracker, optional literal hint toggle, and tactile answer reveal.
public struct QuizView: View {
    @Bindable var store: DeyisStore
    @State private var showLiteralHint = false

    private let choiceLetters = ["A", "B", "C"]

    public init(store: DeyisStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            AnatolianCanvasBackground(patternColor: DeyisPalette.saffronGold, patternOpacity: 0.042)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statsHeaderRibbon

                    if let question = store.currentQuiz {
                        questionPromptCard(question)
                        optionsStack(question)

                        if store.selectedQuizOptionIndex != nil {
                            answerRevealPanel(question)
                        }
                    } else {
                        emptyQuizCard
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 34)
            }
        }
        .navigationTitle("Anlam Avı")
        .deyisInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .automatic) {
                LanguageModeToolbarButton(store: store)
            }
        }
        .onChange(of: store.currentQuiz?.id) { _, _ in
            showLiteralHint = false
        }
    }

    // MARK: - Live Streak & Accuracy Ribbon

    private var statsHeaderRibbon: some View {
        let stats = store.quizStats
        let accuracyPercent = Int((stats.accuracy * 100.0).rounded())

        return HStack(spacing: 10) {
            statTile(
                icon: "flame.fill",
                tint: stats.currentStreak > 0 ? DeyisPalette.pomegranate : DeyisPalette.inkMuted,
                value: "\(stats.currentStreak)",
                label: store.languageMode == .english ? "Streak" : "Seri"
            )

            statTile(
                icon: "crown.fill",
                tint: DeyisPalette.saffronGold,
                value: "\(stats.bestStreak)",
                label: store.languageMode == .english ? "Best" : "Rekor"
            )

            statTile(
                icon: "checkmark.seal.fill",
                tint: DeyisPalette.oliveLeaf,
                value: stats.totalAnswered > 0 ? "%\(accuracyPercent)" : "—",
                label: store.languageMode == .english ? "Accuracy" : "İsabet"
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Güncel seri \(stats.currentStreak), en iyi seri \(stats.bestStreak), doğruluk yüzde \(accuracyPercent)")
    }

    private func statTile(icon: String, tint: Color, value: String, label: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(value)
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .foregroundStyle(DeyisPalette.inkPrimary)
            }
            Text(label)
                .font(DeyisTypography.kicker)
                .foregroundStyle(DeyisPalette.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DeyisPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
        )
    }

    // MARK: - Question Manuscript Card

    private func questionPromptCard(_ question: QuizQuestion) -> some View {
        let saying = question.saying
        let pigment = DeyisPalette.pigment(for: saying.theme)

        return VStack(spacing: 14) {
            HStack {
                PigmentBadge(
                    store.languageMode == .english ? saying.kind.titleEN : saying.kind.titleTR,
                    pigment: pigment
                )
                Spacer()
                Text(store.languageMode == .english ? "Pick the matching meaning" : "Doğru anlamı seç")
                    .font(DeyisTypography.kicker)
                    .foregroundStyle(DeyisPalette.inkMuted)
            }

            IznikMedallion(theme: saying.theme, size: 60)

            Text("“\(saying.textTR)”")
                .font(DeyisTypography.proverbHero)
                .multilineTextAlignment(.center)
                .foregroundStyle(DeyisPalette.inkPrimary)
                .lineSpacing(4)

            Button {
                DeyisHaptics.lightTap()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showLiteralHint.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showLiteralHint ? "lightbulb.fill" : "lightbulb")
                        .font(.caption.weight(.semibold))
                    Text(
                        showLiteralHint
                            ? "“\(saying.literalEN)”"
                            : (store.languageMode == .english ? "Show Literal Hint" : "Kelime İpucu Göster")
                    )
                    .font(showLiteralHint ? DeyisTypography.literalQuote : DeyisTypography.kicker)
                    .multilineTextAlignment(.center)
                }
                .foregroundStyle(DeyisPalette.saffronGold)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(DeyisPalette.saffronGold.opacity(0.11))
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showLiteralHint ? "Kelime ipucu: \(saying.literalEN)" : "Kelime ipucunu göster")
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
    }

    // MARK: - 3 Meaning Choices

    private func optionsStack(_ question: QuizQuestion) -> some View {
        VStack(spacing: 12) {
            ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                quizChoiceButton(question: question, index: index, option: option)
            }
        }
    }

    private func quizChoiceButton(
        question: QuizQuestion,
        index: Int,
        option: QuizQuestion.QuizOption
    ) -> some View {
        let selected = store.selectedQuizOptionIndex
        let isAnswered = selected != nil
        let isCorrectChoice = question.isCorrect(optionIndex: index)
        let isPicked = selected == index

        let borderColor: Color = {
            guard isAnswered else { return DeyisPalette.hairline }
            if isCorrectChoice { return DeyisPalette.oliveLeaf }
            if isPicked { return DeyisPalette.pomegranate }
            return DeyisPalette.hairline.opacity(0.6)
        }()

        let fillColor: Color = {
            guard isAnswered else { return DeyisPalette.cardSurface }
            if isCorrectChoice { return DeyisPalette.oliveLeaf.opacity(0.12) }
            if isPicked { return DeyisPalette.pomegranate.opacity(0.12) }
            return DeyisPalette.cardSurface.opacity(0.75)
        }()

        let badgeLabel = choiceLetters.indices.contains(index) ? choiceLetters[index] : "\(index + 1)"

        return Button {
            guard !isAnswered else { return }
            let correct = store.answerQuiz(optionIndex: index)
            if correct {
                DeyisHaptics.success()
            } else {
                DeyisHaptics.error()
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(badgeLabel)
                    .font(DeyisTypography.badge)
                    .foregroundStyle(isAnswered && isCorrectChoice ? .white : DeyisPalette.inkPrimary)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle().fill(
                            isAnswered && isCorrectChoice
                                ? DeyisPalette.oliveLeaf
                                : (isPicked ? DeyisPalette.pomegranate : DeyisPalette.recessedSurface)
                        )
                    )
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    if store.languageMode != .english {
                        Text(option.meaningTR)
                            .font(DeyisTypography.commentary)
                            .foregroundStyle(DeyisPalette.inkPrimary)
                            .multilineTextAlignment(.leading)
                    }
                    if store.languageMode != .turkish {
                        Text(option.meaningEN)
                            .font(.footnote)
                            .foregroundStyle(DeyisPalette.inkSecondary)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 8)

                if isAnswered {
                    if isCorrectChoice {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(DeyisPalette.oliveLeaf)
                    } else if isPicked {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DeyisPalette.pomegranate)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isAnswered && (isCorrectChoice || isPicked) ? 1.8 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isAnswered)
        .accessibilityLabel("Seçenek \(badgeLabel): \(option.meaningTR)")
        .accessibilityHint("Bu anlamı seçmek için dokunun.")
    }

    // MARK: - Post-Answer Reveal & Progression

    private func answerRevealPanel(_ question: QuizQuestion) -> some View {
        let wasCorrect = store.selectedQuizOptionIndex.map { question.isCorrect(optionIndex: $0) } ?? false
        let accent = wasCorrect ? DeyisPalette.oliveLeaf : DeyisPalette.pomegranate

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: wasCorrect ? "sparkles" : "book.fill")
                    .foregroundStyle(accent)
                Text(
                    wasCorrect
                        ? (store.languageMode == .english ? "Spot on! Streak +1" : "Harika! Doğru bildin")
                        : (store.languageMode == .english ? "Close — here’s the true meaning" : "Bir dahakine — doğru anlamı yukarıda")
                )
                .font(DeyisTypography.badge)
                .foregroundStyle(accent)
            }

            let origin = store.languageMode == .english ? question.saying.originEN : question.saying.originTR
            if !origin.isEmpty {
                Text(origin)
                    .font(.footnote)
                    .foregroundStyle(DeyisPalette.inkSecondary)
                    .lineSpacing(3)
            }

            HStack(spacing: 10) {
                NavigationLink(value: question.saying) {
                    Label(
                        store.languageMode == .english ? "Study Saying" : "Sözü İncele",
                        systemImage: "book.pages"
                    )
                    .font(DeyisTypography.badge)
                    .foregroundStyle(DeyisPalette.inkPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(DeyisPalette.cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(DeyisPalette.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    DeyisHaptics.mediumTap()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        store.nextQuizQuestion()
                    }
                } label: {
                    Label(
                        store.languageMode == .english ? "Next Saying" : "Sonraki Söz",
                        systemImage: "arrow.right"
                    )
                    .font(DeyisTypography.badge)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(DeyisPalette.iznikTurquoise)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sonraki soruya geç")
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(DeyisPalette.recessedSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent.opacity(0.32), lineWidth: 1.2)
        )
    }

    private var emptyQuizCard: some View {
        VStack(spacing: 12) {
            IznikMedallion(theme: .bilgelik, size: 60)
            Text(store.languageMode == .english ? "Ready for a quick meaning hunt?" : "Anlam Avı’na hazır mısın?")
                .font(DeyisTypography.sectionHeading)
                .foregroundStyle(DeyisPalette.inkPrimary)
            Button {
                store.nextQuizQuestion()
            } label: {
                Text(store.languageMode == .english ? "Start Quiz" : "Başla")
                    .font(DeyisTypography.badge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(DeyisPalette.iznikTurquoise))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(DeyisPalette.cardSurface))
    }
}
