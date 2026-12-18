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
                LookupListed(list: whole, label: state.labels.wholeWord, pills: .filled, choose: choose)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
        .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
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
                        .font(.system(size: LookupType.headword, weight: .semibold, design: .serif))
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
                    Image(systemName: "play.fill")
                        .font(.system(size: 10))
                        .frame(width: 26, height: 26)
                        .foregroundStyle(Color(nsColor: failure == nil ? LookupPalette.accent : LookupPalette.warn))
                        .background(Color(nsColor: failure == nil ? LookupPalette.chip : LookupPalette.warnBg),
                                    in: Circle())
                }
                .buttonStyle(.plain)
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
                            .buttonStyle(LookupActionStyle(shape: .inline, link: true))
                            .font(.system(size: LookupType.small, weight: .semibold))
                            .accessibilityLabel(state.labels.commonsFile)
                    }
                    if let credit { LookupHint(credit) }
                }
            }
            if let headword, row.headword.caseInsensitiveCompare(headword) != .orderedSame {
                Text(row.headword).font(.system(size: LookupType.body, weight: .semibold, design: .serif))
                    .foregroundStyle(Color(nsColor: LookupPalette.muted))
            }
            // As GTK's `transcription`, in the text's colour; the labels dim and small.
            if let transcription = row.transcription {
                Text(transcription).font(.system(size: LookupType.body + 0.5))
            }
            if !row.labels.isEmpty { LookupHint(row.labels.joined(separator: ", "), size: LookupType.small) }
        }
    }

    private func lemma(_ word: String) -> some View {
        Button(word) { choose(word) }
            .buttonStyle(LookupActionStyle(shape: .inline, link: true))
            .font(.system(size: LookupType.lemma, weight: .semibold, design: .serif))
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
            // As GTK's `answer`: what it is small and dim, the Russian large, the
            // sentence under it, the other translations on the surface, the source dim.
            VStack(alignment: .leading, spacing: 6) {
                LookupHint(answer.label, size: LookupType.small)
                if let word = answer.word { answerLine(word, isWord: true) }
                if let sentence = answer.sentence { answerLine(sentence, isWord: false) }
                LookupPills(words: answer.pills, kind: .onTint, choose: choose)
                    .padding(.top, 2)
                if let missing = answer.missing { LookupHint(missing) }
                LookupHint(answer.source, size: LookupType.small).padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .background(Color(nsColor: LookupPalette.accentSoft), in: RoundedRectangle(cornerRadius: 14))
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
            .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color(nsColor: LookupPalette.line))
                    .allowsHitTesting(false)
            }
        }
    }

    private func lineSize(_ line: AnswerLine, isWord: Bool) -> CGFloat {
        guard line.state == .translated else { return LookupType.hint }
        return isWord ? LookupType.answerWord : LookupType.body
    }

    private func lineColor(_ line: AnswerLine) -> NSColor {
        switch line.state {
        case .translated: LookupPalette.fg
        case .pending: LookupPalette.muted
        case .failed: LookupPalette.warn
        }
    }

    private func answerLine(_ line: AnswerLine, isWord: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if line.state == .pending {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            Text(line.text)
                .font(.system(size: lineSize(line, isWord: isWord),
                              weight: isWord && line.state == .translated ? .semibold : .regular))
                .foregroundStyle(Color(nsColor: lineColor(line)))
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
    var pills: LookupPillKind = .outline
    let choose: (String) -> Void

    var body: some View {
        switch list {
        case let .items(title, words):
            // A given label ("The word as a whole:") is a hint beside the pills, as on Linux.
            if let label {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    LookupHint(label)
                    LookupPills(words: words, preview: preview, tooltip: title, kind: pills, choose: choose)
                }
            } else {
                LookupCaption(title)
                LookupPills(words: words, preview: preview, tooltip: title, kind: pills, choose: choose)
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
    var kind: LookupPillKind = .outline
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
                        .buttonStyle(LookupActionStyle(shape: .pill(kind)))
                        .font(.system(size: LookupType.pill))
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
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .font(.system(size: LookupType.small, weight: .semibold))
        }
        .buttonStyle(LookupActionStyle(shape: .more))
        // Beside a pronunciation row, itself a flexible LookupFlow, the HStack would squeeze the
        // chip and truncate its label ("8…"). The chip keeps its own width; the row wraps instead.
        .fixedSize()
        .accessibilityLabel(text)
        // GTK's toggle reports Expanded; a selected toggle is the nearest SwiftUI state.
        .accessibilityAddTraits(expanded ? [.isToggle, .isSelected] : .isToggle)
        .help(tooltip)
    }
}

/// A small dim tag: a part of speech in italics, as GTK's `pos`, or with
/// `number` the circled number of a sense or gloss, as GTK's `number`, in the
/// accent while its row is chosen. The circle keeps its width for one and
/// two digits, so the rows' texts start on one line.
struct LookupTag: View {
    let text: String
    var number = false
    var selected = false

    var body: some View {
        if number {
            Text(text)
                .font(.system(size: LookupType.caption, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color(nsColor: selected ? LookupPalette.onAccent : LookupPalette.muted))
                .padding(.horizontal, 4)
                .frame(minWidth: 22, minHeight: 22)
                .background(Color(nsColor: selected ? LookupPalette.accent : LookupPalette.chip), in: Capsule())
        } else {
            Text(text)
                .font(.system(size: LookupType.small))
                .italic()
                .foregroundStyle(Color(nsColor: LookupPalette.muted))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color(nsColor: LookupPalette.chip), in: RoundedRectangle(cornerRadius: 5))
        }
    }
}
