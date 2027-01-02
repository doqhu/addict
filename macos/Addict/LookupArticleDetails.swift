import AddictBridge
import SwiftUI

/// The metrics of a sense or gloss row, as GTK's `sense`, `number` and
/// `explained`: what stands under a chosen row starts where the row's text does.
private enum LookupRow {
    static let padding: CGFloat = 12
    static let number: CGFloat = 22
    static let gap: CGFloat = 12
    static let textInset = padding + number + gap
    static let explained = EdgeInsets(top: 4, leading: textInset, bottom: 10, trailing: padding)
}

struct LookupArticleDetails: View {
    /// As many senses as the panel can show in its first size, below the headword and the answer.
    private static let firstSenses = 9

    let contents: ArticleContents
    let state: LookupResultState
    let dispatch: (LookupEvent) -> Void
    /// False until the top of a new article is on the screen. What is below the edge of the panel comes right
    /// after that, as building it would hold up the rest: a word can have dozens of senses.
    @State private var isWhole = false

    var body: some View {
        let isLong = contents.senses.count > Self.firstSenses
        if !contents.senses.isEmpty || contents.hint != nil {
            VStack(alignment: .leading, spacing: 2) {
                LookupCaption(contents.sensesLabel).padding(.top, 6)
                if let hint = contents.hint { LookupHint(hint).padding(.top, 4).padding(.bottom, 4) }
                ForEach(contents.senses.prefix(isWhole ? .max : Self.firstSenses), id: \.number) { sense in
                    senseRow(sense)
                }
            }
            .onAppear { DispatchQueue.main.async { isWhole = true } }
        }
        if isWhole || !isLong {
            if let synonyms = contents.wordSynonyms {
                synonymGroups(synonyms)
            }
            if let glosses = contents.glosses {
                glossSection(glosses)
            }
        }
    }

    private func senseRow(_ sense: SenseText) -> some View {
        let index = sense.number - 1
        let selected = sense.explained != nil
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                dispatch(.senseChosen(article: state.articleId, index: index))
            } label: {
                HStack(alignment: .top, spacing: LookupRow.gap) {
                    number(sense.number, selected: selected)
                    VStack(alignment: .leading, spacing: 2) {
                        if let explained = sense.explained {
                            LookupHint(explained.mark, size: LookupType.small)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if let pos = sense.pos { LookupTag(text: pos) }
                            Text(sense.definition)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                    if let count = sense.count {
                        LookupHint(count, size: LookupType.small)
                            .monospacedDigit()
                            .padding(.top, 4)
                    }
                }
            }
            .buttonStyle(LookupActionStyle(shape: .row, selected: selected))
            .accessibilityLabel([sense.number.formatted(), sense.explained?.mark, sense.pos,
                                 sense.definition, sense.count].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(selected ? .isSelected : [])

            if let explained = sense.explained {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        LookupListed(list: explained.synonyms,
                                     preview: .init(explained.synonymMore, labels: state.labels),
                                     choose: choose)
                    }
                    definitionAction(.sense(index: index))
                    if let definition = explained.definition {
                        definitionBlock(definition)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(LookupRow.explained)
            }
        }
    }

    @ViewBuilder
    private func synonymGroups(_ synonyms: SynonymTexts) -> some View {
        switch synonyms {
        case let .missing(line):
            LookupHint(line)
        case let .groups(label, count, groups):
            LookupDisclosure(label: label, count: count) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(groups.indices, id: \.self) { index in
                        meaningCard(groups[index])
                    }
                }
            }
        }
    }

    /// As GTK's `meaning`: the headword in the serif, its class as a tag, what
    /// the source says it is, and how many synonyms it has on one line, the
    /// source's whole label as its tooltip; the synonyms in outline under it.
    private func meaningCard(_ group: SynonymGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.headword)
                    .font(.system(size: LookupType.lemma, weight: .semibold, design: .serif))
                if let pos = group.pos { LookupTag(text: pos) }
                Text(group.summary ?? "")
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LookupHint(group.count, size: LookupType.small).monospacedDigit()
            }
            .help(group.metadata ?? "")
            LookupPills(words: group.synonyms,
                        preview: .init(group.synonymMore, labels: state.labels),
                        tooltip: group.headword, choose: choose)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14))
        .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: LookupPalette.line))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func glossSection(_ section: GlossTexts) -> some View {
        switch section {
        case let .missing(line):
            LookupHint(line)
        case let .glosses(glosses):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    LookupCaption(glosses.label)
                    Spacer()
                    LookupHint(glosses.count, size: LookupType.small)
                }
                .padding(.top, 6)
                LookupHint(glosses.hint)
                ForEach(glosses.groups.indices, id: \.self) { index in
                    let group = glosses.groups[index]
                    glossGroup(pos: group.pos) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(group.rows, id: \.index) { row in
                                glossRow(row)
                            }
                        }
                    }
                }
                if !glosses.forms.isEmpty {
                    glossGroup(pos: state.labels.form) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(glosses.forms.indices, id: \.self) { index in
                                formRow(glosses.forms[index])
                            }
                        }
                        .padding(EdgeInsets(top: 12, leading: 12, bottom: 6, trailing: 12))
                    }
                }
            }
        }
    }

    /// As GTK's `gloss-group`: a hairline above, the tag `pos` in a column on
    /// the left and the rows beside it.
    private func glossGroup(pos: String?, @ViewBuilder rows: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if let pos { LookupTag(text: pos) }
            }
            .padding(.top, 12)
            .padding(.leading, 4)
            .frame(width: 84, alignment: .leading)
            rows().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(Color(nsColor: LookupPalette.line)).frame(height: 1)
        }
        .padding(.top, 4)
    }

    private func glossRow(_ row: GlossRow) -> some View {
        let chosen = contents.gloss.flatMap { $0.index == row.index ? $0 : nil }
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                dispatch(.glossChosen(article: state.articleId, index: row.index))
            } label: {
                HStack(alignment: .top, spacing: LookupRow.gap) {
                    number(row.number, selected: chosen != nil)
                    // As GTK's gloss row: the gloss bold, what the source adds dim beside it.
                    LookupFlow(horizontal: 6, vertical: 2) {
                        Text(row.head).fontWeight(.semibold)
                        if let qualifier = row.qualifier {
                            Text(qualifier).foregroundStyle(Color(nsColor: LookupPalette.muted))
                        }
                    }
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(LookupActionStyle(shape: .row, selected: chosen != nil))
            .accessibilityLabel([row.number.formatted(), row.head, row.qualifier]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(chosen != nil ? .isSelected : [])

            if let chosen {
                VStack(alignment: .leading, spacing: 10) {
                    if let definition = chosen.definition { definitionBlock(definition) }
                    if chosen.noKey { LookupHint(state.labels.glossNoKey) }
                    if let word = row.lookup {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            LookupHint(state.labels.lookUpEnglish)
                            Button(word) {
                                dispatch(.lookUpEnglish(article: state.articleId, index: row.index, word: word))
                            }
                            .buttonStyle(LookupActionStyle(shape: .pill(.outline)))
                            .font(.system(size: LookupType.pill))
                            .accessibilityLabel(word)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(LookupRow.explained)
            }
        }
    }

    private func formRow(_ form: FormRow) -> some View {
        LookupFlow {
            number(form.number)
            LookupHint(form.description)
            Button(form.lemma) { choose(form.lemma) }
                .buttonStyle(LookupActionStyle(shape: .inline, link: true))
                .font(.system(size: LookupType.lemma, weight: .semibold, design: .serif))
                .accessibilityLabel(form.lemma)
            if let analysis = form.analysis {
                LookupAnalysisGroups(groups: analysis.groups, labels: state.labels)
            } else if let qualifier = form.qualifier {
                Text(qualifier).foregroundStyle(Color(nsColor: LookupPalette.muted))
            }
        }
    }

    private func number(_ value: UInt64, selected: Bool = false) -> some View {
        LookupTag(text: value.formatted(), number: true, selected: selected)
    }

    /// As GTK's `online-definition`: the other source, tinted with the accent.
    private func definitionBlock(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LookupCaption(block.label)
            Text(block.line)
                .lineSpacing(3)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(Color(nsColor: LookupPalette.accentSoft), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func definitionAction(_ choice: ArticleChoice) -> some View {
        if let action = state.definitionAction {
            Button(action.label) {
                dispatch(.definitionAction(article: state.articleId, choice: choice))
            }
            .buttonStyle(LookupActionStyle(shape: .soft))
            .fontWeight(.medium)
            .accessibilityLabel(action.label)
            .disabled(!action.enabled)
        }
    }

    private func choose(_ word: String) {
        dispatch(.synonymChosen(article: state.articleId, word: word))
    }
}

/// As GTK's `disclosure`: an outlined row with a chevron that turns while
/// `content` is shown, the label and, at the end, how many items it holds.
struct LookupDisclosure<Content: View>: View {
    let label: String
    let count: String
    @ViewBuilder let content: () -> Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(nsColor: LookupPalette.muted))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .accessibilityHidden(true)
                    LookupCaption(label, color: LookupPalette.fg)
                    Spacer(minLength: 8)
                    LookupHint(count, size: LookupType.small)
                }
                .frame(minHeight: 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(LookupActionStyle(shape: .disclosure))
            // The button's own element keeps its press action; only its label is replaced.
            .accessibilityLabel([label, count].joined(separator: ", "))
            .accessibilityAddTraits(open ? [.isButton, .isToggle, .isSelected] : [.isButton, .isToggle])
            if open { content() }
        }
        .padding(.top, 6)
    }
}
