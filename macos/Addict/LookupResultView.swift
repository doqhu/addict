import AddictBridge
import AppKit
import SwiftUI

nonisolated enum LookupPalette {
    static let bg = adaptive(light: 0xf7f2e8, dark: 0x1a1d1b)
    static let head = adaptive(light: 0xeee7d8, dark: 0x2a2e2b)
    static let surface = adaptive(light: 0xfffdf8, dark: 0x232725)
    static let line = adaptive(light: 0xe3dbca, dark: 0x383d39)
    static let lineStrong = adaptive(light: 0x8d8572, dark: 0x7a827c)
    static let fg = adaptive(light: 0x1f2420, dark: 0xede6d8)
    static let muted = adaptive(light: 0x5e5a4f, dark: 0xaca796)
    static let chip = adaptive(light: 0xf0e9da, dark: 0x2f3431)
    static let accent = adaptive(light: 0x2c5a50, dark: 0x8cc3b4)
    static let accentSoft = adaptive(light: 0xe2ebe4, dark: 0x253f39)
    static let onAccent = adaptive(light: 0xffffff, dark: 0x10201c)
    static let warn = adaptive(light: 0x97431f, dark: 0xf0a882)
    static let warnBg = adaptive(light: 0xf7e4d8, dark: 0x3d271c)
    static let good = adaptive(light: 0x21566a, dark: 0x95cbdd)
    static let segmentTrack = adaptive(light: 0xe6dece, dark: 0x2f3431)
    static let illustrationGround = adaptive(light: 0xf2f2f4, dark: 0x2c2c2e)
    static let illustrationRow = adaptive(light: 0xffffff, dark: 0x3a3a3c)
    static let illustrationSwitchOn = adaptive(light: 0x34c759, dark: 0x30d158)
    static let illustrationSwitchOff = adaptive(light: 0xd1d1d6, dark: 0x545458)

    private static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1
            )
        }
    }
}

/// Only the values used by the hosted body. Field edits and unrelated settings
/// updates do not replace the root or change the identity of its controls.
struct LookupResultState: Equatable {
    let labels: PanelLabels
    let banner: PanelBanner?
    let sentence: String
    let words: [ByteRange]
    let chosen: UInt64?
    let textNumber: UInt64
    let article: Article?
    let articleId: ArticleId
    let answer: Answer?
    let tip: String?
    let definitionAction: DefinitionAction?
    let playback: Playback?
    let fatal: Fatal?

    init(_ snapshot: LookupSnapshot) {
        labels = snapshot.panelLabels
        banner = snapshot.banner
        sentence = snapshot.sentence
        words = snapshot.words
        chosen = snapshot.chosen
        textNumber = snapshot.textNumber
        article = snapshot.article
        articleId = snapshot.articleId
        answer = snapshot.answer
        tip = snapshot.loneWordTip
        definitionAction = snapshot.definitionAction
        playback = snapshot.playback
        fatal = snapshot.fatal
    }
}

struct LookupResultView: View {
    var state: LookupResultState?
    var dispatch: (LookupEvent) -> Void
    var restart: () -> Void
    var explainer: Explainer? = nil
    var readShortcut: String? = nil
    var performPermissionAction: () -> Void = {}
    var lookUpCopiedText: () -> Void = {}

    var body: some View {
        Group {
            if let fatal = state?.fatal {
                VStack(spacing: 12) {
                    Text(fatal.heading)
                        .font(.system(size: 20, weight: .bold, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    Text(fatal.text).multilineTextAlignment(.center)
                    Button(fatal.restart, action: restart)
                        .buttonStyle(LookupActionStyle(prominent: true))
                        .accessibilityLabel(fatal.restart)
                        .keyboardShortcut(.defaultAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if let explainer {
                        PermissionExplainer(state: explainer, readShortcut: readShortcut,
                                            perform: performPermissionAction, lookUpCopiedText: lookUpCopiedText)
                    } else if let banner = state?.banner {
                        warning(banner)
                    }
                    if let state, explainer == nil || explainer == .captureRestart {
                        if state.words.count > 1 {
                            LookupSentenceLine(
                                sentence: state.sentence, ranges: state.words, chosen: state.chosen
                            ) { index in
                                dispatch(.wordChosen(text: state.textNumber, index: index))
                            }
                        }
                        ScrollViewReader { scroll in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    LookupArticleView(state: state, dispatch: dispatch)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("top")
                            }
                            .onChange(of: state.articleId.generation) {
                                scroll.scrollTo("top", anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Color(nsColor: LookupPalette.fg))
    }

    private func warning(_ banner: PanelBanner) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(banner.text)
                if let detail = banner.detail { Text(detail) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action = banner.action {
                switch action {
                case let .copy(label):
                    Button(label) { dispatch(.copyPressed) }
                        .buttonStyle(LookupActionStyle())
                        .accessibilityLabel(label)
                case let .retry(label):
                    Button(label) { dispatch(.retryPressed) }
                        .buttonStyle(LookupActionStyle())
                        .accessibilityLabel(label)
                }
            }
        }
        .foregroundStyle(Color(nsColor: LookupPalette.warn))
        .padding(12)
        .background(Color(nsColor: LookupPalette.warnBg), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct LookupSentenceLine: View {
    let sentence: String
    let ranges: [ByteRange]
    let chosen: UInt64?
    let choose: (UInt64) -> Void

    struct Part: Equatable {
        let text: String
        let index: UInt64?
    }

    static func parts(of sentence: String, ranges: [ByteRange]) -> [Part] {
        var parts: [Part] = []
        var cursor = sentence.startIndex
        let utf8 = sentence.utf8
        for (index, range) in ranges.enumerated() {
            guard let begin = Int(exactly: range.start), let end = Int(exactly: range.end),
                  begin < end,
                  let startByte = utf8.index(utf8.startIndex, offsetBy: begin, limitedBy: utf8.endIndex),
                  let endByte = utf8.index(utf8.startIndex, offsetBy: end, limitedBy: utf8.endIndex),
                  let start = String.Index(startByte, within: sentence),
                  let finish = String.Index(endByte, within: sentence),
                  start >= cursor else { continue }
            if start > cursor {
                parts.append(Part(text: String(sentence[cursor..<start]), index: nil))
            }
            parts.append(Part(text: String(sentence[start..<finish]), index: UInt64(index)))
            cursor = finish
        }
        if cursor < sentence.endIndex {
            parts.append(Part(text: String(sentence[cursor...]), index: nil))
        }
        return parts
    }

    var body: some View {
        LookupFlow(horizontal: 0, vertical: 3) {
            let parts = Self.parts(of: sentence, ranges: ranges)
            ForEach(parts.indices, id: \.self) { position in
                let part = parts[position]
                if let index = part.index {
                    Button { choose(index) } label: {
                        Text(part.text)
                            .fontWeight(chosen == index ? .bold : .regular)
                    }
                    .buttonStyle(LookupActionStyle(shape: .inline))
                    .accessibilityLabel(part.text)
                    .accessibilityAddTraits(chosen == index ? .isSelected : [])
                } else {
                    Text(part.text)
                }
            }
        }
        .font(.system(size: 14))
    }
}

/// A wrapping row for words, pills and compact pieces of an article.
struct LookupFlow: Layout {
    var horizontal: CGFloat = 6
    var vertical: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrange(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, layout.frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.midY),
                          anchor: .leading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        var rowStart = 0
        var frames: [CGRect] = []
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal
                : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                for index in rowStart..<frames.count {
                    frames[index].origin.y += (rowHeight - frames[index].height) / 2
                }
                x = 0
                y += rowHeight + vertical
                rowHeight = 0
                rowStart = frames.count
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + horizontal
        }
        for index in rowStart..<frames.count {
            frames[index].origin.y += (rowHeight - frames[index].height) / 2
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), frames)
    }
}

struct LookupActionStyle: ButtonStyle {
    enum Shape { case control, inline, pill, row }

    var shape: Shape = .control
    var prominent = false
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        ActionLabel(configuration: configuration, style: self)
    }

    private struct ActionLabel: View {
        let configuration: Configuration
        let style: LookupActionStyle
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @State private var hovering = false

        var body: some View {
            let corner: CGFloat = style.shape == .pill ? 100 : 6
            let outline = RoundedRectangle(cornerRadius: corner)
            configuration.label
                .padding(.horizontal, style.shape == .inline ? 0 : 8)
                .padding(.vertical, style.shape == .inline ? 0 : 4)
                .background(fill, in: outline)
                .foregroundStyle(foreground)
                .overlay {
                    outline.strokeBorder(focused ? Color(nsColor: LookupPalette.accent) : border,
                                         lineWidth: focused ? 2 : 1)
                }
                .contentShape(outline)
                .onHover { hovering = $0 }
        }

        private var fill: Color {
            if style.prominent { return Color(nsColor: LookupPalette.accent) }
            if style.selected || configuration.isPressed || (enabled && hovering) {
                return Color(nsColor: LookupPalette.accentSoft)
            }
            switch style.shape {
            case .control: return Color(nsColor: LookupPalette.surface)
            case .pill: return Color(nsColor: LookupPalette.chip)
            case .inline, .row: return .clear
            }
        }

        private var foreground: Color {
            if !enabled { return Color(nsColor: LookupPalette.muted) }
            if style.prominent { return Color(nsColor: LookupPalette.onAccent) }
            if style.shape == .pill { return Color(nsColor: LookupPalette.accent) }
            return Color(nsColor: LookupPalette.fg)
        }

        private var border: Color {
            style.shape == .control ? Color(nsColor: LookupPalette.lineStrong) : .clear
        }
    }
}

struct LookupCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.44)
            .textCase(.uppercase)
            .foregroundStyle(Color(nsColor: LookupPalette.muted))
            .accessibilityAddTraits(.isHeader)
    }
}

struct LookupHint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12))
            .foregroundStyle(Color(nsColor: LookupPalette.muted))
    }
}
