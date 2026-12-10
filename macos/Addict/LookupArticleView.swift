import AddictBridge
import SwiftUI

struct LookupArticleView: View {
    let state: LookupResultState
    let dispatch: (LookupEvent) -> Void

    var body: some View {
        if state.article != nil || state.answer != nil {
            VStack(alignment: .leading, spacing: 12) {
                LookupArticleCard(state: state, dispatch: dispatch)
                if let tip = state.tip {
                    LookupHint(tip)
                }
                if let article = state.article {
                    LookupArticleDetails(contents: article.contents, state: state, dispatch: dispatch)
                }
            }
            .id(state.articleId.generation)
        }
    }
}

private struct LookupArticleCard: View {
    let state: LookupResultState
    let dispatch: (LookupEvent) -> Void
    @State private var morePronunciations = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let article = state.article {
                headword(article)
                if let line = article.contents.line ?? article.contents.elsewhere {
                    Text(line).textSelection(.enabled)
                }
            }
            if let answer = state.answer {
                LookupAnswerView(answer: answer, labels: state.labels, choose: choose, dispatch: dispatch)
            }
            if let analysis = state.article?.contents.analysis {
                ForEach(analysis.lines.indices, id: \.self) { index in
                    let line = analysis.lines[index]
                    LookupFlow {
                        lemma(line.lemma)
                        LookupAnalysisGroups(groups: line.groups, labels: state.labels)
                    }
                }
                if let note = analysis.note {
                    LookupHint(note).textSelection(.enabled)
                }
            }
            if let whole = state.answer?.whole {
                LookupListed(list: whole, label: state.labels.wholeWord, choose: choose)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: LookupPalette.line))
                .allowsHitTesting(false)
        }
    }

    private func headword(_ article: Article) -> some View {
        let rows = article.contents.pronunciations
        let preview = min(rows.count, Int(clamping: state.labels.pronunciationPreview))
        return VStack(alignment: .leading, spacing: 4) {
            LookupFlow(horizontal: 12, vertical: 4) {
                if let word = article.headword {
                    Text(word)
                        .font(.system(size: 28, weight: .semibold, design: .serif))
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                }
                // As GTK's `lead`, the preview pronunciations and the toggle are one item of the
                // headword line, so the toggle never wraps onto a line of its own.
                if preview > 0 || article.contents.pronunciationMore != nil {
                    HStack(spacing: 12) {
                        ForEach(0..<preview, id: \.self) { index in
                            pronunciation(rows[index], headword: article.headword)
                        }
                        if let more = article.contents.pronunciationMore {
                            LookupMoreToggle(more: more, less: state.labels.showLess,
                                             tooltip: state.labels.morePronunciations,
                                             expanded: $morePronunciations)
                        }
                    }
                }
            }
            if morePronunciations, article.contents.pronunciationMore != nil {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(preview..<rows.count, id: \.self) { index in
                        pronunciation(rows[index], headword: article.headword)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func pronunciation(_ row: PronunciationText, headword: String?) -> some View {
        LookupFlow {
            if let url = row.audio {
                let playback = state.playback.flatMap { $0.url == url ? $0.state : nil }
                let busy = playback == .fetching || playback == .playing
                // As on Linux, a failure is the button's tooltip and description, not a line.
                let failure: String? = if case let .failed(detail) = playback { detail } else { nil }
                Button {
                    dispatch(.playPressed(article: state.articleId, url: url))
                } label: {
                    Image(systemName: "play.fill").imageScale(.small)
                }
                .buttonStyle(LookupActionStyle())
                .accessibilityLabel(state.labels.play)
                .accessibilityHint(failure ?? "")
                .help(failure ?? state.labels.play)
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                if case let .ended(credit) = playback {
                    if let commons = row.commonsUrl {
                        Button(state.labels.commonsFile) { dispatch(.openPressed(url: commons)) }
                            .buttonStyle(LookupActionStyle(shape: .inline))
                            .accessibilityLabel(state.labels.commonsFile)
                    }
                    if let credit { LookupHint(credit) }
                }
            }
            if let headword, row.headword.caseInsensitiveCompare(headword) != .orderedSame {
                Text(row.headword).font(.system(size: 14, weight: .semibold, design: .serif))
                    .foregroundStyle(Color(nsColor: LookupPalette.muted))
            }
            if let transcription = row.transcription { LookupHint(transcription) }
            if !row.labels.isEmpty { LookupHint(row.labels.joined(separator: ", ")) }
        }
    }

    private func lemma(_ word: String) -> some View {
        Button(word) { choose(word) }
            .buttonStyle(LookupActionStyle(shape: .inline))
            .font(.system(size: 14, weight: .semibold, design: .serif))
            .accessibilityLabel(word)
    }

    private func choose(_ word: String) {
        dispatch(.synonymChosen(article: state.articleId, word: word))
    }
}

private struct LookupAnswerView: View {
    let answer: Answer
    let labels: PanelLabels
    let choose: (String) -> Void
    let dispatch: (LookupEvent) -> Void

    var body: some View {
        // The answer box holds only the answer; the missing-key note is its own
        // row in the card, as on Linux.
        if answer.word != nil || answer.sentence != nil || answer.missing != nil {
            VStack(alignment: .leading, spacing: 8) {
                LookupCaption(answer.label)
                if let word = answer.word { answerLine(word, isWord: true) }
                if let sentence = answer.sentence { answerLine(sentence, isWord: false) }
                LookupPills(words: answer.pills, choose: choose)
                if let missing = answer.missing { LookupHint(missing) }
                LookupHint(answer.source)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(nsColor: LookupPalette.accentSoft), in: RoundedRectangle(cornerRadius: 8))
        }
        if answer.noKey {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(Color(nsColor: LookupPalette.muted))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(labels.noKeyLine)
                    LookupHint(labels.noKeyHint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(labels.addKey) { dispatch(.settingsOpened) }
                    .buttonStyle(LookupActionStyle())
                    .accessibilityLabel(labels.addKey)
            }
        }
    }

    private func answerLine(_ line: AnswerLine, isWord: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if line.state == .pending {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            Text(line.text)
                .font(.system(size: isWord && line.state == .translated ? 19 : 12,
                              weight: isWord && line.state == .translated ? .semibold : .regular))
                .textSelection(.enabled)
        }
    }
}

struct LookupAnalysisGroups: View {
    let groups: [AnalysisGroup]
    let labels: PanelLabels

    var body: some View {
        LookupHint(labels.analysisDash)
        ForEach(groups.indices, id: \.self) { index in
            let group = groups[index]
            if index > 0 { LookupHint(labels.analysisSeparator) }
            HStack(spacing: 4) {
                if let persons = group.persons { LookupTag(text: persons) }
                if let tense = group.tense { LookupHint(tense) }
                if let mood = group.mood { LookupHint(mood) }
            }
        }
    }
}

struct LookupListed: View {
    let list: Listed
    var label: String? = nil
    var preview: LookupPills.Preview? = nil
    let choose: (String) -> Void

    var body: some View {
        switch list {
        case let .items(title, words):
            // A given label ("The word as a whole:") is a hint beside the pills, as on Linux.
            if let label {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    LookupHint(label)
                    LookupPills(words: words, preview: preview, tooltip: title, choose: choose)
                }
            } else {
                LookupCaption(title)
                LookupPills(words: words, preview: preview, tooltip: title, choose: choose)
            }
        case let .missing(line):
            if let label { LookupHint(label) }
            LookupHint(line)
        }
    }
}

struct LookupPills: View {
    struct Preview {
        let count: Int
        let more: String
        let less: String

        init?(_ more: String?, labels: PanelLabels) {
            guard let more else { return nil }
            self.more = more
            less = labels.showLess
            count = Int(clamping: labels.synonymPreview)
        }
    }

    let words: [String]
    var preview: Preview? = nil
    var tooltip: String = ""
    let choose: (String) -> Void
    @State private var expanded = false

    var body: some View {
        let end = min(preview?.count ?? words.count, words.count)
        if !words.isEmpty {
            // As on Linux, the hidden pills join the same lines and the toggle stays last.
            LookupFlow {
                ForEach(0..<(expanded ? words.count : end), id: \.self) { index in
                    let word = words[index]
                    Button(word) { choose(word) }
                        .buttonStyle(LookupActionStyle(shape: .pill))
                        .font(.system(size: 11))
                        .accessibilityLabel(word)
                }
                if let preview, end < words.count {
                    LookupMoreToggle(more: preview.more, less: preview.less, tooltip: tooltip, expanded: $expanded)
                }
            }
        }
    }
}

/// The chip that shows the hidden items while `expanded`: `more`, or `less`
/// once expanded, beside a chevron that turns, as Linux's `show_more_toggle`.
/// The whole chip is the button.
private struct LookupMoreToggle: View {
    let more: String
    let less: String
    let tooltip: String
    @SwiftUI.Binding var expanded: Bool

    var body: some View {
        let text = expanded ? less : more
        Button { expanded.toggle() } label: {
            HStack(spacing: 4) {
                Text(text)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 11))
        }
        .buttonStyle(LookupActionStyle(shape: .pill))
        // Beside a pronunciation row, itself a flexible LookupFlow, the HStack would squeeze the
        // chip and truncate its label ("8…"). The chip keeps its own width; the row wraps instead.
        .fixedSize()
        .accessibilityLabel(text)
        // GTK's toggle reports Expanded; a selected toggle is the nearest SwiftUI state.
        .accessibilityAddTraits(expanded ? [.isToggle, .isSelected] : .isToggle)
        .help(tooltip)
    }
}

struct LookupTag: View {
    let text: String
    var number = false

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .italic(!number)
            .foregroundStyle(Color(nsColor: LookupPalette.muted))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(nsColor: LookupPalette.chip), in: RoundedRectangle(cornerRadius: number ? 100 : 4))
    }
}
