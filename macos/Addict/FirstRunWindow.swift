import AddictBridge
import AppKit
import Combine
import SwiftUI

@MainActor
final class FirstRunWindow: NSObject, NSWindowDelegate {
    private let state = OfferWindowState()
    private let dispatch: (LookupEvent) -> Void
    private var present: UInt64 = 0
    private(set) var window: NSWindow?
    /// Runs before the window is brought to the front, so the shell can hide the floating panel.
    var willPresent: (() -> Void)?

    init(dispatch: @escaping (LookupEvent) -> Void) {
        self.dispatch = dispatch
    }

    nonisolated deinit {}

    func apply(_ snapshot: LookupSnapshot) {
        let previous = state.snapshot?.downloads.offer?.id
        let requested = snapshot.downloads.present > present
        present = snapshot.downloads.present
        guard let offer = snapshot.downloads.offer else {
            tearDown()
            return
        }
        let newOffer = offer.id != previous
        if newOffer { tearDown() }
        state.snapshot = snapshot
        guard requested || (newOffer && !offer.recovery) else { return }

        if window == nil {
            let window = OfferPanelWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            let host = NSHostingController(rootView: OfferPage(state: state, dispatch: dispatch) { [weak self] in
                self?.window?.orderOut(nil)
            })
            host.sizingOptions = []
            window.contentViewController = host
            window.setContentSize(NSSize(width: 560, height: 460))
            window.isReleasedWhenClosed = false
            window.backgroundColor = LookupPalette.head
            window.title = offer.recovery ? snapshot.offerLabels.title : snapshot.offerLabels.windowTitle
            window.delegate = self
            window.center()
            self.window = window
        }
        willPresent?()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        if newOffer && !offer.recovery {
            dispatch(.offerPresented(id: offer.id))
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func tearDown() {
        if let window {
            window.orderOut(nil)
            window.delegate = nil
            window.contentViewController = nil
            window.close()
            self.window = nil
        }
        state.snapshot = nil
    }
}

private final class OfferPanelWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            orderOut(nil)
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class OfferWindowState: ObservableObject {
    @Combine.Published var snapshot: LookupSnapshot?

    // SwiftUI may release the model while draining an AppKit autorelease pool.
    nonisolated deinit {}
}

private struct OfferPage: View {
    @ObservedObject var state: OfferWindowState
    let dispatch: (LookupEvent) -> Void
    let hide: () -> Void

    var body: some View {
        if let snapshot = state.snapshot, let offer = snapshot.downloads.offer {
            let labels = snapshot.offerLabels
            VStack(alignment: .leading, spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let line = offer.firstRun?.stepLine {
                            indicator(line, phase: offer.phase)
                        }
                        content(offer, labels, settings: snapshot.settingsLabels)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                footer(offer, labels)
            }
            .padding(24)
            .background(Color(nsColor: LookupPalette.bg))
            .foregroundStyle(Color(nsColor: LookupPalette.fg))
            .tint(Color(nsColor: LookupPalette.accent))
        }
    }

    private func indicator(_ line: String, phase: OfferPhase) -> some View {
        let count = switch phase {
        case .listing(.myLanguage): 1
        case .listing(.shortcuts): 2
        default: 3
        }
        return HStack(spacing: 6) {
            ForEach(0..<3) { dot in
                Circle()
                    .fill(Color(nsColor: dot < count ? LookupPalette.accent : LookupPalette.lineStrong)
                        .opacity(dot < count ? 1 : 0.4))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            hint(line)
        }
    }

    @ViewBuilder
    private func content(_ offer: Offer, _ labels: OfferLabels, settings: SettingsLabels) -> some View {
        switch offer.phase {
        case .listing(.myLanguage):
            hint(offer.eyebrow)
            heading(labels.heading)
            Text(labels.languageBody)
            languagePicker(offer, labels, settings)
            hint(labels.myLanguageHint)
        case .listing(.shortcuts):
            // The platform may offer only Read (no Capture without OCR).
            let single = offer.firstRun?.shortcuts.count == 1
            heading(single ? labels.shortcutHeading : labels.shortcutsHeading)
            if let firstRun = offer.firstRun {
                Text(firstRun.shortcutsBody)
                ForEach(firstRun.shortcuts, id: \.action) { row in
                    paper {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.title).fontWeight(.semibold)
                                hint(row.description)
                                hint(row.binding)
                            }
                            Spacer()
                            ShortcutRecorders(labels: settings).recorder(row.action, title: row.title)
                        }
                    }
                }
            }
            hint(single ? labels.shortcutNote : labels.shortcutsNote)
        case .listing:
            if offer.recovery { hint(offer.eyebrow) }
            heading(offer.recovery ? labels.recoveryHeading : labels.title)
            Text(labels.body)
            ForEach(offer.listed, id: \.name) { index in
                paper {
                    HStack {
                        sourceName(index)
                        Spacer()
                        hint(index.sizeText)
                    }
                }
                .help(index.credit ?? "")
            }
            if let line = offer.firstRun?.totalLine { hint(line) }
            if offer.recovery { hint(labels.credit) }
        case .installing:
            if offer.recovery { hint(offer.progress?.step ?? offer.eyebrow) }
            heading(labels.installingHeading)
            Text(labels.installingBody)
            if let progress = offer.progress { progressCard(progress) }
            queue(offer, labels, installing: true)
            if let points = offer.firstRun?.howItWorks {
                VStack(alignment: .leading, spacing: 8) {
                    Text(labels.howItWorks).fontWeight(.semibold)
                    ForEach(points, id: \.self) { Text($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(nsColor: LookupPalette.accentSoft), in: RoundedRectangle(cornerRadius: 10))
            }
            if offer.recovery { hint(labels.retry) }
        case let .ended(title, text, complete):
            if complete {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 38))
                        .foregroundStyle(Color(nsColor: LookupPalette.good))
                        .accessibilityHidden(true)
                    heading(title)
                    Text(offer.recovery ? text : labels.readyBody)
                    if let line = offer.firstRun?.readyLine { hint(line) }
                    hint(labels.credit)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
            } else {
                heading(title)
                Text(text)
                queue(offer, labels, installing: false)
                hint(offer.recovery ? labels.credit : labels.afterFailure)
            }
        }
    }

    private func languagePicker(_ offer: Offer, _ labels: OfferLabels, _ settings: SettingsLabels) -> some View {
        let selection = SwiftUI.Binding(get: { offer.myLanguage }, set: { language in
            guard let current = state.snapshot?.downloads.offer,
                  current.id == offer.id, language != current.myLanguage else { return }
            dispatch(.myLanguageChosen(language: language))
        })
        return paper {
            Picker(labels.myLanguage, selection: selection) {
                ForEach(Array(zip([Language.en, .es, .ca, .ru], settings.myLanguageNames)), id: \.0) { option in
                    Text(option.1).tag(option.0)
                }
            }
            .pickerStyle(.radioGroup)
        }
    }

    private func progressCard(_ progress: OfferProgress) -> some View {
        paper {
            VStack(alignment: .leading, spacing: 5) {
                Text(progress.current).fontWeight(.semibold)
                hint(progress.bytes)
                ProgressView(value: progress.fraction)
                hint(progress.counts)
            }
        }
    }

    private func sourceName(_ index: AddictBridge.Published) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(index.name)
            hint(index.title)
        }
    }

    private func queue(_ offer: Offer, _ labels: OfferLabels, installing: Bool) -> some View {
        ForEach(offer.queue ?? [], id: \.index.name) { row in
            paper {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        sourceName(row.index)
                        Spacer()
                        Text(row.statusText)
                            .font(.callout)
                            .foregroundStyle(Color(nsColor: row.state == .installed ? LookupPalette.good : LookupPalette.muted))
                        if installing {
                            switch row.state {
                            case .queued, .running:
                                Button {
                                    dispatch(.offerCancelPressed(id: offer.id, name: row.index.name))
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .accessibilityLabel(Text(labels.cancel))
                                .accessibilityValue(Text(row.index.name))
                                .help(labels.cancel)
                            default:
                                EmptyView()
                            }
                        }
                    }
                    if case .running = row.state {
                        ProgressView(value: Double(row.percent), total: 100)
                    }
                    if let reason = row.reason { hint(reason) }
                }
            }
            .help(row.index.credit ?? "")
        }
    }

    private func footer(_ offer: Offer, _ labels: OfferLabels) -> some View {
        HStack {
            switch offer.phase {
            case let .listing(step):
                Button(offer.recovery ? labels.close : labels.notNow) {
                    dispatch(.offerNotNowPressed(id: offer.id))
                }
                Spacer()
                if step == .shortcuts || step == .confirm {
                    Button(labels.back) { dispatch(.offerBackPressed(id: offer.id)) }
                }
                if step == .myLanguage || step == .shortcuts {
                    Button(labels.continueButton) { dispatch(.offerContinuePressed(id: offer.id)) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(offer.recovery ? labels.download : labels.title) {
                        dispatch(.offerDownloadPressed(id: offer.id))
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(offer.listed.isEmpty)
                }
            case .installing:
                Spacer()
                Button(labels.cancelAll) { dispatch(.offerCancelPressed(id: offer.id, name: nil)) }
            case let .ended(_, _, complete):
                Spacer()
                if complete && !offer.recovery {
                    Button(labels.start) { dispatch(.offerStartPressed(id: offer.id)) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(labels.close, action: hide)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 26, weight: .bold, design: .serif))
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(Color(nsColor: LookupPalette.muted))
    }

    private func paper<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: LookupPalette.line)))
    }
}
