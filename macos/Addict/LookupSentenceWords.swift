import AppKit
import SwiftUI

/// The words of the sentence in one AppKit view. Every Read brings another sentence, and a SwiftUI
/// button per word took up to half of the time the panel needed to appear. The view draws the whole
/// text at once; the buttons on top of it take the clicks and the accessibility of their words.
struct LookupSentenceWords: NSViewRepresentable {
    let parts: [LookupSentenceLine.Part]
    let chosen: UInt64?
    let choose: (UInt64) -> Void

    func makeNSView(context: Context) -> LookupSentenceView { LookupSentenceView() }

    func updateNSView(_ view: LookupSentenceView, context: Context) {
        view.choose = choose
        view.show(parts, chosen: chosen)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LookupSentenceView, context: Context) -> CGSize? {
        nsView.arrange(width: proposal.width ?? .infinity).size
    }
}

final class LookupSentenceView: NSView {
    private static let rowSpacing: CGFloat = 3
    private static let drawing: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    var choose: (UInt64) -> Void = { _ in }
    private var parts: [LookupSentenceLine.Part] = []
    private var chosen: UInt64?
    private var texts: [NSAttributedString] = []
    /// The size of each text on one line; empty until it is asked for.
    private var ideals: [CGSize] = []
    private var words: [LookupWordButton] = []
    /// What stands between the words, for accessibility, by its place in `parts`.
    private var gaps: [Int: NSAccessibilityElement] = [:]

    override var isFlipped: Bool { true }

    func show(_ parts: [LookupSentenceLine.Part], chosen: UInt64?) {
        guard parts != self.parts || chosen != self.chosen else { return }
        self.parts = parts
        self.chosen = chosen
        texts = parts.map { part in
            let bold = part.index != nil && part.index == chosen
            let font = NSFont.systemFont(ofSize: LookupType.sentence, weight: bold ? .bold : .regular)
            // The line height of SwiftUI, which rounds the sum and not its parts.
            let line = NSMutableParagraphStyle()
            line.minimumLineHeight = (font.ascender - font.descender + font.leading).rounded()
            return NSAttributedString(string: part.text, attributes: [
                .font: font, .foregroundColor: LookupPalette.fg, .paragraphStyle: line,
            ])
        }
        ideals = []
        updateWords()
        gaps = [:]
        for (place, part) in parts.enumerated()
            where part.index == nil && part.text.contains(where: { !$0.isWhitespace }) {
            let gap = NSAccessibilityElement()
            gap.setAccessibilityRole(.staticText)
            gap.setAccessibilityValue(part.text)
            gap.setAccessibilityEnabled(true)
            gap.setAccessibilityParent(self)
            gaps[place] = gap
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }

    /// One button per word. Those that exist are used again, as making them is what takes time.
    private func updateWords() {
        let shown = parts.filter { $0.index != nil }
        while words.count > shown.count { words.removeLast().removeFromSuperview() }
        while words.count < shown.count {
            let word = LookupWordButton()
            word.target = self
            word.action = #selector(pressed)
            words.append(word)
            addSubview(word)
        }
        for (word, part) in zip(words, shown) {
            word.index = part.index ?? 0
            let selected = part.index == chosen
            // The cell of a button is what accessibility sees.
            word.cell?.setAccessibilityLabel(part.text)
            word.cell?.setAccessibilitySelected(selected)
        }
    }

    @objc private func pressed(_ word: LookupWordButton) { choose(word.index) }

    /// Rows as `LookupFlow` makes them: a part that does not fit starts the next row, and one that is
    /// wider than the view wraps inside it.
    func arrange(width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        if ideals.count != texts.count { ideals = texts.map { measure($0, width: .greatestFiniteMagnitude) } }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        var rowStart = 0
        var frames: [CGRect] = []
        func centerRow() {
            for index in rowStart..<frames.count { frames[index].origin.y += (rowHeight - frames[index].height) / 2 }
            rowStart = frames.count
        }
        for (text, ideal) in zip(texts, ideals) {
            let size = ideal.width <= width ? ideal : measure(text, width: width)
            if x > 0, x + size.width > width {
                centerRow()
                x = 0
                y += rowHeight + Self.rowSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rowHeight = max(rowHeight, size.height)
            x += size.width
            usedWidth = max(usedWidth, x)
        }
        centerRow()
        return (CGSize(width: usedWidth, height: y + rowHeight), frames)
    }

    /// SwiftUI gives a text whole pixels.
    private func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        let size = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                     options: Self.drawing).size
        let scale = window?.backingScaleFactor ?? 2
        return CGSize(width: (size.width * scale).rounded(.up) / scale,
                      height: (size.height * scale).rounded(.up) / scale)
    }

    override func layout() {
        super.layout()
        var buttons = words.makeIterator()
        for (place, frame) in arrange(width: bounds.width).frames.enumerated() {
            if parts[place].index != nil {
                buttons.next()?.frame = frame
            } else {
                // The space of a parent has its origin at the bottom.
                gaps[place]?.setAccessibilityFrameInParentSpace(
                    CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height))
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // AppKit rounds the ascent of a line up, SwiftUI to the nearest point.
        let ascent = NSFont.systemFont(ofSize: LookupType.sentence).ascender
        let shift = ascent.rounded() - ascent.rounded(.up)
        for (text, frame) in zip(texts, arrange(width: bounds.width).frames) {
            text.draw(with: frame.offsetBy(dx: 0, dy: shift), options: Self.drawing)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        var buttons = words.makeIterator()
        return parts.indices.compactMap { place -> Any? in
            parts[place].index != nil ? buttons.next()?.cell : gaps[place]
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        ideals = []
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }
}

/// Lies over its drawn word. It never has the keyboard focus: see `LookupSentenceLine.takesTab`.
private final class LookupWordButton: NSButton {
    var index: UInt64 = 0

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        refusesFirstResponder = true
    }

    required init?(coder: NSCoder) { fatalError("Words are built in code") }

    override func draw(_ dirtyRect: NSRect) {}
}
