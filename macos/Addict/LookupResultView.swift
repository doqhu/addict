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

/// The sizes of the result's text, as the GTK stylesheet's em sizes over a
/// 14-point body: GTK's default 11-point face is about 14.7 pixels, so 13
/// points read smaller and denser than the Linux window.
enum LookupType {
    static let body: CGFloat = 14
    static let sentence: CGFloat = 16
    static let hint: CGFloat = 12.5
    static let small: CGFloat = 11.5
    static let caption: CGFloat = 10.5
    static let pill: CGFloat = 12.5
    static let headword: CGFloat = 32
    static let answerWord: CGFloat = 24
    static let lemma: CGFloat = 15.5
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
    /// False while the panel is closed, and for the first frame of an opened panel whose text is new. The card
    /// is built all the same, but nobody can see it.
    var showsCard = true
    /// The state whose card is built although `state` is newer: the first frame does not wait for the new one.
    var staleCard: LookupResultState?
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
                        let card = staleCard ?? state
                        ScrollViewReader { scroll in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    LookupArticleView(state: card, dispatch: dispatch)
                                        .opacity(showsCard ? 1 : 0)
                                        .accessibilityHidden(!showsCard)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("top")
                            }
                            .scrollIndicators(showsCard ? .automatic : .never)
                            .onChange(of: card.articleId.generation) {
                                scroll.scrollTo("top", anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .font(.system(size: LookupType.body))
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
        .background(Color(nsColor: LookupPalette.warnBg), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct LookupSentenceLine: View {
    let sentence: String
    let ranges: [ByteRange]
    let chosen: UInt64?
    /// With "Keyboard navigation" on in macOS, Tab goes through the words and on into the article. Only the
    /// buttons of SwiftUI pass the focus on, so that setting has them, although they take longer to appear.
    var takesTab = NSApp.isFullKeyboardAccessEnabled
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
        let parts = Self.parts(of: sentence, ranges: ranges)
        Group {
            if takesTab {
                LookupFlow(horizontal: 0, vertical: 3) {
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
                .font(.system(size: LookupType.sentence))
            } else {
                LookupSentenceWords(parts: parts, chosen: chosen, choose: choose)
            }
        }
        .padding(.horizontal, 4)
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

/// What a pill is: a synonym in outline, a translation on the chip, or a
/// translation on the surface inside the tinted answer, as GTK's `pill outline`
/// and `pill small`.
enum LookupPillKind { case outline, filled, onTint }

/// The buttons of the result, each the shape of its GTK class: `control` a
/// bordered button, `inline` a bare word or link, `pill` a synonym or
/// translation, `more` the toggle after hidden pills, `row` a sense or gloss,
/// `soft` a borderless button on the chip, and `disclosure` an outlined row.
struct LookupActionStyle: ButtonStyle {
    enum Shape { case control, inline, pill(LookupPillKind), more, row, soft, disclosure }

    var shape: Shape = .control
    var prominent = false
    var selected = false
    /// For `inline`: a link in the accent, underlined while hovered.
    var link = false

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
            let outline = LookupOutline(corner: corner)
            configuration.label
                .underline(style.link && hovering && enabled)
                .padding(.horizontal, padding.width)
                .padding(.vertical, padding.height)
                .background(fill, in: outline)
                .foregroundStyle(foreground)
                .overlay {
                    if focused {
                        outline.strokeBorder(Color(nsColor: LookupPalette.accent), lineWidth: 2)
                    } else if let border {
                        outline.strokeBorder(border, lineWidth: 1)
                    }
                }
                .contentShape(outline)
                .onHover { hovering = $0 }
        }

        private var active: Bool { configuration.isPressed || (enabled && hovering) }

        /// `nil` for a capsule.
        private var corner: CGFloat? {
            switch style.shape {
            case .pill, .more: nil
            case .row, .control: 10
            case .soft: 9
            case .disclosure: 12
            case .inline: 4
            }
        }

        private var padding: CGSize {
            switch style.shape {
            case .inline: CGSize(width: 0, height: 0)
            case .pill: CGSize(width: 10, height: 3)
            case .more: CGSize(width: 9, height: 3)
            case .row: CGSize(width: 12, height: 10)
            case .soft: CGSize(width: 12, height: 7)
            case .control: CGSize(width: 10, height: 5)
            case .disclosure: CGSize(width: 12, height: 0)
            }
        }

        private var fill: Color {
            if style.prominent { return Color(nsColor: LookupPalette.accent) }
            switch style.shape {
            case .row:
                if style.selected { return Color(nsColor: LookupPalette.accentSoft) }
                return active ? Color(nsColor: LookupPalette.chip) : .clear
            case let .pill(kind):
                if active || style.selected { return Color(nsColor: LookupPalette.accentSoft) }
                switch kind {
                case .outline: return .clear
                case .filled: return Color(nsColor: LookupPalette.chip)
                case .onTint: return Color(nsColor: LookupPalette.surface)
                }
            case .more, .soft:
                return Color(nsColor: active ? LookupPalette.line : LookupPalette.chip)
            case .control:
                return Color(nsColor: active || style.selected ? LookupPalette.chip : LookupPalette.surface)
            case .disclosure:
                return active ? Color(nsColor: LookupPalette.chip) : .clear
            case .inline:
                return .clear
            }
        }

        private var foreground: Color {
            if !enabled { return Color(nsColor: LookupPalette.muted) }
            if style.prominent { return Color(nsColor: LookupPalette.onAccent) }
            if case .more = style.shape { return Color(nsColor: LookupPalette.accent) }
            if style.link { return Color(nsColor: LookupPalette.accent) }
            return Color(nsColor: LookupPalette.fg)
        }

        private var border: Color? {
            switch style.shape {
            case .control: Color(nsColor: LookupPalette.lineStrong)
            case .disclosure: Color(nsColor: LookupPalette.line)
            // A hovered pill takes a ring of the accent, as GTK's `pill-link:hover`.
            case .pill(.outline): Color(nsColor: active ? LookupPalette.accent : LookupPalette.line)
            case .pill: active ? Color(nsColor: LookupPalette.accent) : nil
            default: nil
            }
        }
    }
}

/// A rounded rectangle whose radius never passes half its height, or with no
/// `corner` a capsule with circular ends: a continuous corner as large as half
/// the height cannot round the ends and leaves them flat and notched.
nonisolated struct LookupOutline: InsettableShape {
    var corner: CGFloat?
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let frame = rect.insetBy(dx: inset, dy: inset)
        guard let corner else { return Capsule(style: .circular).path(in: frame) }
        let radius = min(max(corner - inset, 0), min(frame.width, frame.height) / 2)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: frame)
    }

    func inset(by amount: CGFloat) -> LookupOutline {
        LookupOutline(corner: corner, inset: inset + amount)
    }
}

struct LookupCaption: View {
    let text: String
    var color = LookupPalette.muted

    init(_ text: String, color: NSColor = LookupPalette.muted) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: LookupType.caption, weight: .semibold))
            .tracking(0.63)
            .textCase(.uppercase)
            .foregroundStyle(Color(nsColor: color))
            .accessibilityAddTraits(.isHeader)
    }
}

struct LookupHint: View {
    let text: String
    var size = LookupType.hint

    init(_ text: String, size: CGFloat = LookupType.hint) {
        self.text = text
        self.size = size
    }

    var body: some View {
        Text(text).font(.system(size: size))
            .foregroundStyle(Color(nsColor: LookupPalette.muted))
    }
}
