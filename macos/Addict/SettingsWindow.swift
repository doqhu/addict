import AddictBridge
import AppKit
import Combine
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general = "General"
    case shortcuts = "Shortcuts"
    case dictionaries = "Dictionaries"
    case deepL = "DeepL"
    case updates = "Updates"

    var title: String {
        switch self {
        case .general: tr("General")
        case .shortcuts: tr("Shortcuts")
        case .dictionaries: tr("Dictionaries")
        case .deepL: "DeepL"
        case .updates: tr("Updates")
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .dictionaries: "books.vertical"
        case .deepL: "globe"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    /// Every tab has this height; the General tab with each of its rows fits.
    static let pageHeight: CGFloat = 380

    private let state = SettingsState()
    private var tabs: SettingsTabs?
    private let dispatch: (LookupEvent) -> Void
    private let updater: Updater
    private(set) var window: NSWindow?
    var importTitle: String? { state.snapshot?.settingsLabels.importTitle }
    var selectedTab: SettingsTab {
        let index = tabs?.selectedTabViewItemIndex ?? -1
        return SettingsTab.allCases.indices.contains(index) ? SettingsTab.allCases[index] : .general
    }
    var keyEntry: String {
        get { state.keyEntry }
        set { state.keyEntry = newValue }
    }

    init(updater: Updater, dispatch: @escaping (LookupEvent) -> Void) {
        self.updater = updater
        self.dispatch = dispatch
    }

    nonisolated deinit {}

    func apply(_ snapshot: LookupSnapshot) {
        if snapshot.settings.keyEntryClears > (state.snapshot?.settings.keyEntryClears ?? 0) {
            state.keyEntry = ""
        }
        state.snapshot = snapshot
    }

    func show(_ tab: SettingsTab? = nil) {
        if window == nil {
            let tabs = SettingsTabs()
            tabs.tabStyle = .toolbar
            tabs.transitionOptions = []
            for page in SettingsTab.allCases {
                let host = NSHostingController(rootView: SettingsPage(
                    tab: page, state: state, updater: updater, dispatch: dispatch
                ))
                let item = NSTabViewItem(viewController: host)
                item.label = page.title
                item.image = NSImage(systemSymbolName: page.icon, accessibilityDescription: nil)
                tabs.addTabViewItem(item)
            }
            let window = SettingsPanelWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.backgroundColor = LookupPalette.head
            window.title = SettingsTab.general.title
            window.setContentSize(NSSize(width: 600, height: SettingsWindow.pageHeight))
            window.delegate = self
            window.center()
            self.tabs = tabs
            self.window = window
        }
        if let tab, let index = SettingsTab.allCases.firstIndex(of: tab) {
            tabs?.selectedTabViewItemIndex = index
        }
        window?.title = selectedTab.title
        updater.refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        dispatch(.settingsOpened)
    }

    // Closing Settings keeps its tabs available for reopening. At app shutdown,
    // detach their AppKit views on the main actor before releasing the window.
    func tearDown() {
        guard let window else { return }
        window.close()
        window.delegate = nil
        window.contentViewController = nil
        self.window = nil
        tabs = nil
    }

    func windowWillClose(_ notification: Notification) {
        state.keyEntry = ""
    }
}

private final class SettingsPanelWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, attachedSheet == nil {
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }
}

private final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        if let title = tabViewItem?.label { view.window?.title = title }
    }
}

@MainActor
private final class SettingsState: ObservableObject {
    @Combine.Published var snapshot: LookupSnapshot?
    @Combine.Published var keyEntry = ""

    // SwiftUI may release the model while draining an AppKit autorelease pool.
    nonisolated deinit {}
}

struct SettingsRow<Control: View>: View {
    let title: String
    @ViewBuilder let control: () -> Control

    init(_ title: String = "", @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.control = control
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .multilineTextAlignment(.trailing)
                .frame(width: 154, alignment: .trailing)
                .frame(minHeight: 22)
                .accessibilityHidden(true)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SettingsPage: View {
    let tab: SettingsTab
    @ObservedObject var state: SettingsState
    let updater: Updater
    let dispatch: (LookupEvent) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The Updates tab is the shell's own (AD-8) and needs no snapshot.
            if tab == .updates {
                UpdatesPage(updater: updater)
            } else if let snapshot = state.snapshot {
                let labels = snapshot.settingsLabels
                let settings = snapshot.settings
                switch tab {
                case .general: general(settings, labels)
                case .shortcuts:
                    ShortcutRecorders(labels: labels)
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 4) {
                            hint(settings.shortcutsHint ?? "")
                            hint(settings.statusLine)
                            if case let .notBound(detail) = settings.binding {
                                hint(detail)
                            }
                        }
                    }
                case .dictionaries:
                    SettingsRow(labels.importLabel) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button(labels.downloadDictionaries) { dispatch(.downloadPressed) }
                                Button(labels.importButton) { dispatch(.importPressed) }
                                    .disabled(settings.importBusy)
                            }
                            hint(snapshot.downloads.settingsLine)
                            hint(settings.importText)
                        }
                    }
                case .deepL: deepL(settings, labels)
                case .updates: EmptyView()
                }
            }
        }
        .padding(20)
        .frame(width: 600, height: SettingsWindow.pageHeight, alignment: .topLeading)
        .background(Color(nsColor: LookupPalette.bg))
        .foregroundStyle(Color(nsColor: LookupPalette.fg))
        .tint(Color(nsColor: LookupPalette.accent))
    }

    @ViewBuilder
    private func general(_ settings: AddictBridge.Settings, _ labels: SettingsLabels) -> some View {
        SettingsRow(labels.myLanguage) {
            VStack(alignment: .leading, spacing: 4) {
                Picker(labels.myLanguage, selection: choice(settings.myLanguage) { .myLanguageChosen(language: $0) }) {
                    ForEach(Array(zip([Language.en, .es, .ca, .ru], labels.myLanguageNames)), id: \.0) { option in
                        Text(option.1).tag(option.0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                hint(labels.myLanguageHint)
            }
        }
        if settings.englishShown {
            SettingsRow(labels.englishSpelling) {
                Picker(labels.englishSpelling, selection: choice(settings.english) { .englishChosen(english: $0) }) {
                    ForEach(Array(zip([English.us, .gb], labels.englishNames)), id: \.0) { option in
                        Text(option.1).tag(option.0)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        Divider()
        SettingsRow {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(labels.atOnce, isOn: choice(settings.atOnce) { .atOnceChosen(on: $0) })
                hint(labels.atOnceHint)
            }
        }
        SettingsRow(labels.startAtLogin) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(labels.startAtLogin, isOn: choice(settings.loginOn) { .loginItemToggled(on: $0) })
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!settings.loginSensitive)
                hint(settings.loginLine)
            }
        }
        Divider()
        SettingsRow(labels.interfaceLanguage) {
            VStack(alignment: .leading, spacing: 4) {
                Picker(labels.interfaceLanguage, selection: choice(settings.interface) { .interfaceChosen(choice: $0) }) {
                    ForEach(Array(zip(interfaceChoices(), labels.interfaceNames)), id: \.0) { option in
                        Text(option.1).tag(option.0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                if settings.interfaceRestart {
                    HStack {
                        hint(labels.interfaceHint)
                        Button(labels.interfaceRestart) { dispatch(.restartPressed) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func deepL(_ settings: AddictBridge.Settings, _ labels: SettingsLabels) -> some View {
        SettingsRow(labels.deepLKey) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SecureField(labels.deepLKey, text: $state.keyEntry, prompt: Text(settings.keyPlaceholder))
                        .onSubmit(saveKey)
                    Button(labels.saveKey, action: saveKey)
                        .disabled(state.keyEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if settings.keyRemovable {
                        Button(labels.removeKey) { dispatch(.removeKeyPressed) }
                    }
                }
                Text(settings.keyText)
                hint(settings.keyLine)
                hint(settings.keyPlace)
                hint(labels.keyNote)
            }
        }
        Divider()
        SettingsRow(labels.cache) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(settings.cacheText)
                    Spacer()
                    Button(labels.clearCache) { dispatch(.clearCachePressed) }
                }
                hint(settings.cacheLine)
            }
        }
    }

    private func choice<Value: Equatable>(_ value: Value, event: @escaping (Value) -> LookupEvent) -> SwiftUI.Binding<Value> {
        SwiftUI.Binding(get: { value }, set: { if $0 != value { dispatch(event($0)) } })
    }

    private func saveKey() {
        let key = state.keyEntry.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { dispatch(.saveKey(key: .entered(key: key))) }
    }

    private func hint(_ text: String) -> some View {
        SettingsHint(text: text)
    }
}

private struct SettingsHint: View {
    let text: String

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(.callout)
                .foregroundStyle(Color(nsColor: LookupPalette.muted))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Sparkle's preferences and the last check. The texts are the shell's.
private struct UpdatesPage: View {
    @ObservedObject var updater: Updater

    var body: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(tr("Check for updates automatically"), isOn: $updater.automaticallyChecks)
                SettingsHint(text: tr("When a new version is out, a dot appears on the menu-bar icon. Nothing opens on its own."))
            }
        }
        SettingsRow {
            VStack(alignment: .leading, spacing: 4) {
                Button(tr("Check Now")) { updater.checkForUpdates() }
                    .disabled(!updater.canCheck)
                SettingsHint(text: Updater.statusLine(
                    version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                    lastChecked: updater.lastChecked, now: Date(), calendar: Updater.interfaceCalendar
                ))
            }
        }
    }
}
