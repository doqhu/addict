import AddictBridge
import AppKit
import SwiftUI

@MainActor
final class AboutWindow {
    private(set) var window: NSWindow?

    func show() {
        if window == nil {
            let info = aboutInfo()
            let host = NSHostingController(rootView: AboutPages(info: info))
            let window = AboutPanelWindow(contentViewController: host)
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.backgroundColor = LookupPalette.head
            window.title = info.windowTitle
            window.setContentSize(NSSize(width: 520, height: 520))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func tearDown() {
        window?.close()
        window?.contentViewController = nil
        window = nil
    }
}

private final class AboutPanelWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }
}

private struct AboutPages: View {
    let info: AboutInfo
    private let icon = Bundle.main.url(forResource: "64", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
    @State private var page = Page.about

    private enum Page { case about, credits }

    var body: some View {
        VStack(spacing: 16) {
            Picker(info.windowTitle, selection: $page) {
                Text(info.aboutLabel).tag(Page.about)
                Text(info.creditsLabel).tag(Page.credits)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()

            switch page {
            case .about: aboutPage
            case .credits: creditsPage
            }
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: LookupPalette.bg))
        .foregroundStyle(Color(nsColor: LookupPalette.fg))
        .tint(Color(nsColor: LookupPalette.accent))
    }

    private var aboutPage: some View {
        VStack(spacing: 10) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
            }
            Text(info.name).font(.title).bold()
            Text(info.summary).foregroundStyle(Color(nsColor: LookupPalette.muted))
            VStack(spacing: 12) {
                fact(info.versionLabel) { Text(info.version) }
                Divider()
                fact(info.licenseLabel) { Text(info.license) }
                Divider()
                fact(info.sourceLabel) {
                    if let repository = URL(string: info.repository) {
                        Link(info.repositoryText, destination: repository)
                    }
                }
            }
            .padding(16)
            .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: LookupPalette.line)))
            .padding(.top, 12)
        }
        .padding(.horizontal, 28)
        .frame(maxHeight: .infinity)
    }

    private func fact(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Color(nsColor: LookupPalette.muted))
            Spacer()
            value()
        }
    }

    private var creditsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(info.sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                        ForEach(section.rows, id: \.name) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.name).bold()
                                Text(Self.linkedCredit(row.credit))
                                Text(row.license).foregroundStyle(Color(nsColor: LookupPalette.muted))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
        }
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func linkedCredit(_ credit: String) -> AttributedString {
        var text = AttributedString(credit)
        let range = NSRange(credit.startIndex..., in: credit)
        for match in linkDetector?.matches(in: credit, range: range) ?? [] {
            guard let url = match.url,
                  let range = Range(match.range, in: credit),
                  credit[range].hasPrefix("http://") || credit[range].hasPrefix("https://"),
                  let lower = AttributedString.Index(range.lowerBound, within: text),
                  let upper = AttributedString.Index(range.upperBound, within: text) else { continue }
            text[lower..<upper].link = url
        }
        return text
    }
}
