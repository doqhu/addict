import AddictBridge
import SwiftUI

struct LookupArticleDetails: View {
    let contents: ArticleContents
    let state: LookupResultState
    let dispatch: (LookupEvent) -> Void

    var body: some View {
        if !contents.senses.isEmpty || contents.hint != nil {
            VStack(alignment: .leading, spacing: 6) {
                LookupCaption(contents.sensesLabel)
                if let hint = contents.hint { LookupHint(hint) }
                ForEach(contents.senses, id: \.number) { sense in
                    senseRow(sense)
                }
            }
        }
        if let synonyms = contents.wordSynonyms {
            synonymGroups(synonyms)
        }
        if let glosses = contents.glosses {
            glossSection(glosses)
        }
    }

    private func senseRow(_ sense: SenseText) -> some View {
        let index = sense.number - 1
        let selected = sense.explained != nil
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                dispatch(.senseChosen(article: state.articleId, index: index))
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    number(sense.number)
                    VStack(alignment: .leading, spacing: 4) {
                        if let explained = sense.explained {
                            LookupHint(explained.mark)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if let pos = sense.pos { LookupTag(text: pos) }
                            Text(sense.definition)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let count = sense.count { LookupHint(count) }
                }
            }
            .buttonStyle(LookupActionStyle(shape: .row, selected: selected))
            .accessibilityLabel([sense.number.formatted(), sense.explained?.mark, sense.pos,
                                 sense.definition, sense.count].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(selected ? .isSelected : [])

            if let explained = sense.explained {
                VStack(alignment: .leading, spacing: 6) {
                    LookupListed(list: explained.synonyms,
                                 preview: .init(explained.synonymMore, labels: state.labels),
                                 choose: choose)
                    definitionAction(.sense(index: index))
                    if let definition = explained.definition {
                        definitionBlock(definition)
                    }
                }
                .padding(.leading, 24)
            }
        }
    }

    @ViewBuilder
    private func synonymGroups(_ synonyms: SynonymTexts) -> some View {
        switch synonyms {
        case let .missing(line):
            LookupHint(line)
        case let .groups(label, count, groups):
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(groups.indices, id: \.self) { index in
                        let group = groups[index]
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.headword).fontWeight(.semibold)
                            if !group.definition.isEmpty { LookupHint(group.definition) }
                            if let metadata = group.metadata { LookupHint(metadata) }
                            LookupPills(words: group.synonyms,
                                        preview: .init(group.synonymMore, labels: state.labels),
                                        tooltip: group.headword, choose: choose)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            } label: {
                HStack {
                    LookupCaption(label)
                    LookupHint(count)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([label, count].joined(separator: ", "))
            }
        }
    }

    @ViewBuilder
    private func glossSection(_ section: GlossTexts) -> some View {
        switch section {
        case let .missing(line):
            LookupHint(line)
        case let .glosses(glosses):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    LookupCaption(glosses.label)
                    Spacer()
                    LookupHint(glosses.count)
                }
                LookupHint(glosses.hint)
                ForEach(glosses.groups.indices, id: \.self) { index in
                    let group = glosses.groups[index]
                    Divider()
                    if let pos = group.pos { LookupTag(text: pos) }
                    ForEach(group.rows, id: \.index) { row in
                        glossRow(row)
                    }
                }
                if !glosses.forms.isEmpty {
                    Divider()
                    LookupTag(text: state.labels.form)
                    ForEach(glosses.forms.indices, id: \.self) { index in
                        formRow(glosses.forms[index])
                    }
                }
            }
        }
    }

    private func glossRow(_ row: GlossRow) -> some View {
        let chosen = contents.gloss.flatMap { $0.index == row.index ? $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                dispatch(.glossChosen(article: state.articleId, index: row.index))
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    number(row.number)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.head).fontWeight(.semibold)
                        if let qualifier = row.qualifier { LookupHint(qualifier) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(LookupActionStyle(shape: .row, selected: chosen != nil))
            .accessibilityLabel([row.number.formatted(), row.head, row.qualifier]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(chosen != nil ? .isSelected : [])

            if let chosen {
                VStack(alignment: .leading, spacing: 6) {
                    if let definition = chosen.definition { definitionBlock(definition) }
                    if chosen.noKey { LookupHint(state.labels.glossNoKey) }
                    if let word = row.lookup {
                        LookupFlow {
                            LookupHint(state.labels.lookUpEnglish)
                            Button(word) {
                                dispatch(.lookUpEnglish(article: state.articleId, index: row.index, word: word))
                            }
                            .buttonStyle(LookupActionStyle(shape: .pill))
                            .accessibilityLabel(word)
                        }
                    }
                }
                .padding(.leading, 24)
            }
        }
    }

    private func formRow(_ form: FormRow) -> some View {
        LookupFlow {
            number(form.number)
            LookupHint(form.description)
            Button(form.lemma) { choose(form.lemma) }
                .buttonStyle(LookupActionStyle(shape: .inline))
                .font(.system(size: 14, weight: .semibold, design: .serif))
                .accessibilityLabel(form.lemma)
            if let analysis = form.analysis {
                LookupAnalysisGroups(groups: analysis.groups, labels: state.labels)
            } else if let qualifier = form.qualifier {
                LookupHint(qualifier)
            }
        }
    }

    private func number(_ value: UInt64) -> some View {
        LookupTag(text: value.formatted(), number: true)
    }

    private func definitionBlock(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LookupCaption(block.label)
            Text(block.line).textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func definitionAction(_ choice: ArticleChoice) -> some View {
        if let action = state.definitionAction {
            Button(action.label) {
                dispatch(.definitionAction(article: state.articleId, choice: choice))
            }
            .buttonStyle(LookupActionStyle())
            .accessibilityLabel(action.label)
            .disabled(!action.enabled)
        }
    }

    private func choose(_ word: String) {
        dispatch(.synonymChosen(article: state.articleId, word: word))
    }
}
