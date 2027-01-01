import SwiftUI

enum Explainer: Equatable {
    case readAsk, readSwitch, captureAsk, captureSwitch, captureRestart
    /// Addict may read in some apps, and this is not one of them.
    case readApp(name: String)

    var action: PermissionAction {
        switch self {
        case .readAsk, .readSwitch, .readApp: .read
        case .captureAsk, .captureSwitch, .captureRestart: .capture
        }
    }

    func heading(on page: SelectionPage = .current) -> String {
        switch self {
        case .readAsk: tr("Let Addict read what you select")
        case .readSwitch:
            switch page {
            case .accessibility: tr("Turn on the switch next to Addict")
            case .protectionOverride: tr("Add Addict to the list")
            }
        case let .readApp(name): tr("Let Addict read in {app}", ["app": name])
        case .captureAsk, .captureSwitch: tr("Let Addict read an area of the screen")
        case .captureRestart: tr("Screen Recording is on. Restart Addict once so macOS lets it read the screen.")
        }
    }

    func explanation(readShortcut: String?, on page: SelectionPage = .current) -> String? {
        switch self {
        case .readAsk:
            switch page {
            case .accessibility:
                tr("To read the word you selected in another app, macOS needs you to allow Addict once in Accessibility. Addict reads only the selection, and only when you press the shortcut.")
            case .protectionOverride:
                tr("To read the word you selected in another app, macOS needs you to allow Addict once in System & App Protection Override. Addict reads only the selection, and only when you press the shortcut.")
            }
        case .readSwitch:
            switch page {
            case .accessibility:
                readShortcut.map {
                    tr("It's in the list that opens. Then press {shortcut} again on your selection.", ["shortcut": $0])
                } ?? tr("It's in the list that opens.")
            case .protectionOverride:
                readShortcut.map {
                    tr("Click + on the page that opens, choose Addict, then Override System Protections. Then press {shortcut} again on your selection.", ["shortcut": $0])
                } ?? tr("Click + on the page that opens, choose Addict, then Override System Protections.")
            }
        case let .readApp(name):
            readShortcut.map {
                tr("You allowed Addict in some apps only. Click Addict in the list that opens, then add {app} or turn on Control Your Entire Mac and All Apps. Then press {shortcut} again on your selection.", ["app": name, "shortcut": $0])
            } ?? tr("You allowed Addict in some apps only. Click Addict in the list that opens, then add {app} or turn on Control Your Entire Mac and All Apps.", ["app": name])
        case .captureAsk, .captureSwitch:
            tr("To read text from the area you draw, macOS needs you to allow Addict once in Screen Recording. Addict looks only at that area, on this Mac, and keeps no picture.")
        case .captureRestart: nil
        }
    }

    func button(on page: SelectionPage = .current) -> String {
        switch self {
        case .readAsk:
            switch page {
            case .accessibility: tr("Allow Accessibility…")
            case .protectionOverride: tr("Allow Access…")
            }
        case .captureAsk: tr("Allow Screen Recording…")
        case .readSwitch, .readApp, .captureSwitch: tr("Open System Settings")
        case .captureRestart: tr("Restart Addict")
        }
    }

    /// Whether the page that opens has a switch for Addict, as the picture shows.
    func hasSwitch(on page: SelectionPage = .current) -> Bool {
        if case .readApp = self { return false }
        return action == .capture || page == .accessibility
    }

    var copyHint: String? {
        guard action == .read else { return nil }
        return tr("Until then, copy the text with ⌘C and look it up from the clipboard.")
    }
}

struct PermissionExplainer: View {
    let state: Explainer
    let readShortcut: String?
    let perform: () -> Void
    let lookUpCopiedText: () -> Void

    var body: some View {
        if state == .captureRestart {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    restartMessage.fixedSize()
                    Spacer(minLength: 0)
                    restartButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    restartMessage
                    restartButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: LookupPalette.warnBg), in: RoundedRectangle(cornerRadius: 8))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            guidance.frame(minWidth: 260)
                            if state.hasSwitch() { switchIllustration }
                        }
                        VStack(alignment: .leading, spacing: 14) {
                            guidance
                            if state.hasSwitch() { switchIllustration }
                        }
                    }
                    .padding(16)
                    .background(Color(nsColor: LookupPalette.surface), in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color(nsColor: LookupPalette.line), lineWidth: 1)
                            .allowsHitTesting(false)
                    }

                }
            }
        }
    }

    private var guidance: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(state.heading())
                .font(.system(size: 20, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
            if let explanation = state.explanation(readShortcut: readShortcut) {
                Text(explanation)
            }
            Button(state.button(), action: perform)
                .buttonStyle(LookupActionStyle(prominent: true))
                .accessibilityLabel(state.button())
                .keyboardShortcut(.defaultAction)
            if let hint = state.copyHint {
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: LookupPalette.muted))
                Button(tr("Look up copied text"), action: lookUpCopiedText)
                    .buttonStyle(LookupActionStyle())
                    .accessibilityLabel(tr("Look up copied text"))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var restartMessage: some View {
        Label(state.heading(), systemImage: "arrow.clockwise")
            .foregroundStyle(Color(nsColor: LookupPalette.warn))
    }

    private var restartButton: some View {
        Button(state.button(), action: perform)
            .buttonStyle(LookupActionStyle())
            .accessibilityLabel(state.button())
    }

    private var switchIllustration: some View {
        VStack(spacing: 4) {
            switchRow(on: false).opacity(0.35)
            switchRow(on: true)
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color(nsColor: LookupPalette.accent), lineWidth: 2)
                }
            switchRow(on: false).opacity(0.35)
        }
        .padding(8)
        .frame(width: 150)
        .background(Color(nsColor: LookupPalette.illustrationGround), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("The Addict row with its switch turned on"))
        .accessibilityAddTraits(.isImage)
    }

    private func switchRow(on: Bool) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(nsColor: on ? LookupPalette.accent : LookupPalette.muted))
                .frame(width: 16, height: 16)
            if on {
                Text("Addict").font(.system(size: 11))
            } else {
                Capsule()
                    .fill(Color(nsColor: LookupPalette.muted))
                    .frame(width: 22, height: 3)
            }
            Spacer(minLength: 0)
            Capsule()
                .fill(Color(nsColor: on ? LookupPalette.illustrationSwitchOn : LookupPalette.illustrationSwitchOff))
                .frame(width: 26, height: 15)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 12, height: 12).padding(1.5)
                }
        }
        .padding(6)
        .background(Color(nsColor: LookupPalette.illustrationRow), in: RoundedRectangle(cornerRadius: 6))
    }
}
