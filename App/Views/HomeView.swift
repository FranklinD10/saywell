import DictationCore
import SwiftUI

/// The home feed: a greeting, this week in numbers, and every dictation as a card, by day.
struct HomeView: View {
    let model: AppModel
    /// The dictation that is open. Setting it opens one: pushed on one page, beside the feed on two.
    @Binding var selection: UUID?
    /// The card to mark as open, when the open dictation shows beside the feed.
    var highlighted: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                hero
                SetupCard(model: model).padding(.top, 14)
                RenewalCard()
                feed.padding(.top, 8)
                MadeBy().padding(.top, 44)
            }
            .padding(.horizontal, 18)
            // Room for the tab bar floating over the end of the list.
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: UUID.self) { id in
            DictationDetailView(model: model, id: id)
        }
    }

    private var header: some View {
        HStack {
            Text("FrApps").font(Theme.display(18, weight: .bold)).foregroundStyle(Theme.accentText)
            Spacer()
            if let until = model.bridge.listeningUntil {
                Button {
                    Brain.recordsFromApp = false
                    Task { await model.bridge.stopListening() }
                } label: {
                    Label(
                        until == .distantFuture
                            ? "Listening for the keyboard"
                            : "Listening until \(until.formatted(date: .omitted, time: .shortened))",
                        systemImage: "dot.radiowaves.left.and.right")
                }
                .font(.caption)
                .foregroundStyle(Theme.accentText)
                .accessibilityHint("Turns listening off")
            }
        }
        .frame(height: 30)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    /// The name, what it does, and this week in numbers, on one charcoal card.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                BarsMark(height: 68, color: Theme.accent, ring: Theme.onHeroSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saywell").font(Theme.display(34, weight: .bold)).foregroundStyle(Theme.onHero)
                    Text("Your voice, typed.").font(Theme.display(17)).foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
            }
            stats
        }
        .padding(20)
        .background(Theme.hero, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var stats: some View {
        let week = HistoryDigest.week(model.dictations, now: .now)
        return HStack(alignment: .top, spacing: 8) {
            StatTile(value: week.words.formatted(), label: "words this week")
            StatTile(value: week.dropped.formatted(), label: "words removed")
            StatTile(
                value: week.averageCleanupSeconds.map { "\($0.formatted(.number.precision(.fractionLength(1)))) s" } ?? "–",
                label: "average cleanup")
        }
        // The tiles share the height of the tallest, whose label may wrap.
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var feed: some View {
        let days = HistoryDigest.days(model.dictations, now: .now)
        if days.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Nothing yet.")
                    .font(Theme.display(22))
                    .foregroundStyle(Theme.text)
                Text("Tap the mic and say something. Your dictations collect here, tidied.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
            .padding(.top, 28)
        } else {
            ForEach(days, id: \.title) { day in
                Text(day.title)
                    .font(Theme.display(20))
                    .foregroundStyle(Theme.text)
                    .padding(.top, 18)
                    .padding(.bottom, 8)
                ForEach(day.dictations) { dictation in
                    Button {
                        selection = dictation.id
                    } label: {
                        EntryCard(dictation: dictation, isOpen: dictation.id == highlighted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(dictation.id == highlighted ? .isSelected : [])
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") { model.copy(dictation.bestText) }
                        Button("Delete", systemImage: "trash", role: .destructive) { model.delete(dictation) }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.onHero)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.onHeroSecondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// One dictation in the feed: what was typed, when, and what the cleanup did.
private struct EntryCard: View {
    let dictation: Dictation
    var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(dictation.bestText.isEmpty ? "No text. Open to retry from the recording." : dictation.bestText)
                .font(.body)
                .foregroundStyle(dictation.bestText.isEmpty ? Theme.secondary : Theme.text)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                Text(dictation.createdAt, format: .dateTime.hour().minute())
                #if DEBUG
                    if dictation.isTestCase {
                        Text("· test case").foregroundStyle(Theme.accentText)
                    }
                #endif
                Spacer(minLength: 8)
                Text(HistoryDigest.summary(dictation))
                    .foregroundStyle(summaryIsGood ? Theme.accentText : Theme.secondary)
            }
            .font(.caption)
            .foregroundStyle(Theme.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(isOpen ? Theme.accent : Theme.hairline, lineWidth: isOpen ? 1.5 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }

    /// Blue when the cleanup changed something.
    private var summaryIsGood: Bool {
        let summary = HistoryDigest.summary(dictation)
        return summary.hasSuffix("removed") || summary == "Punctuation fixed"
    }
}

/// A reminder on the home screen for setup that was skipped or is still under way.
struct SetupCard: View {
    let model: AppModel

    var body: some View {
        if !model.onboarding.keyboardEnabled {
            card(
                title: "Finish setup", detail: "Add the Saywell keyboard to dictate in any app.", action: "Set it up"
            ) { model.onboarding.open(at: .keyboardSetup) }
        }
    }

    private func card(title: String, detail: String, action: String? = nil, perform: (() -> Void)? = nil) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentText)
                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            if let action, let perform {
                Button(action, action: perform)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.accent.opacity(0.4), lineWidth: 1))
        .accessibilityIdentifier("setupCard")
    }
}
