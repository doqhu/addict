import AddictBridge
@testable import Addict
import AppKit
import XCTest

nonisolated private final class FixtureImage: ForeignImage {
    let token: UInt64

    init(token: UInt64) { self.token = token }

    func identity() -> UInt64 { token }
}

final class LookupBridgeTests: XCTestCase {
    @MainActor
    func testTypedLookupThroughTheProductionBridge() async throws {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertTrue(NSApplication.shared.isRunning)
        XCTAssertEqual(ProcessInfo.processInfo.environment["ADDICT_HOSTED_TEST"], "1")

        let files = FileManager.default
        let temporary = files.temporaryDirectory.appending(path: UUID().uuidString)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "FixtureProfile", withExtension: nil
        ))
        try files.copyItem(at: fixture, to: temporary)
        defer { try? files.removeItem(at: temporary) }

        let panel = LookupPanelController { _ in }
        // Simulate text already entered locally when older snapshots reach AppKit.
        panel.field.stringValue = "bank"
        var snapshots: [LookupSnapshot] = []
        var panelEffects: [String] = []
        var effectFields: [String] = []
        var acceptingRenders = true
        let renderer = MainQueueRenderer { snapshot, effects, callbackOnMain in
            guard acceptingRenders else { return }
            XCTAssertFalse(callbackOnMain, "The Rust renderer must run off the main thread")
            XCTAssertTrue(Thread.isMainThread, "AppKit must run on the main thread")
            XCTAssertEqual(snapshot.revision, (snapshots.last?.revision ?? 0) + 1)
            if let previous = snapshots.last {
                XCTAssertGreaterThanOrEqual(snapshot.fieldRevision, previous.fieldRevision)
            }
            panel.apply(snapshot)
            XCTAssertEqual(panel.field.stringValue, "bank", "Unchanged field revisions preserve typing")
            snapshots.append(snapshot)
            for effect in effects {
                switch effect {
                case .showPanel(readSequence: nil): panelEffects.append("show")
                case .hidePanel: panelEffects.append("hide")
                default: continue
                }
                effectFields.append(snapshot.fieldText)
            }
        }

        var controller: LookupController? = try startLookup(
            in: Profile.fixture(at: temporary), renderer: renderer
        )
        defer {
            acceptingRenders = false
            controller = nil
        }

        let events: [LookupEvent] = [
            .reopened, .fieldEdited(text: "b", replaced: false, source: nil),
            .fieldEdited(text: "ban", replaced: false, source: nil), .fieldEdited(text: "bank", replaced: false, source: nil),
            .fieldSubmitted, .dismissPressed, .panelClosed, .reopened
        ]
        for event in events {
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }

        let expectedEffects = ["show", "hide", "show"]
        let definition = "the ground alongside a river"
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        // Yield to NSApplication's main run loop so DispatchQueue.main drains on the real main thread.
        while clock.now < deadline {
            if panelEffects.count >= expectedEffects.count,
               snapshots.last?.downloads.indexes?.definitions == .open,
               snapshots.last?.article?.definitions.contains(definition) == true {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertGreaterThanOrEqual(snapshots.count, 4)
        XCTAssertTrue(snapshots.contains { $0.fieldText == "ban" })
        XCTAssertEqual(snapshots.last?.fieldText, "bank")
        XCTAssertEqual(snapshots.last?.article?.headword, "bank")
        XCTAssertTrue(snapshots.last?.article?.definitions.contains(definition) == true)
        XCTAssertEqual(panelEffects, expectedEffects)
        XCTAssertEqual(effectFields, ["", "bank", "bank"])
        let article = try XCTUnwrap(snapshots.last?.article)
        XCTAssertEqual(article.contents.senses.map(\.definition), article.definitions)
        XCTAssertEqual(Set(article.definitions), [definition, "a financial institution"])
        let answered = try XCTUnwrap(snapshots.last)
        XCTAssertEqual(answered.articleId.text, answered.textNumber)
        XCTAssertEqual(answered.settings.reading, .en)
        XCTAssertEqual(answered.downloads.indexes?.definitions, .open)
        XCTAssertNil(answered.playback)
        XCTAssertNil(answered.fatal)
        XCTAssertEqual(controller?.dispatch(event: .senseChosen(article: answered.articleId, index: 1)), true)
        try await waitFor { snapshots.last?.choiceRevision == answered.choiceRevision + 1 }
        XCTAssertEqual(snapshots.last?.choice, .sense(index: 1))
    }

    @MainActor
    func testControllerBatchesKeepEffectsAndOpaqueImageThroughCancellation() async throws {
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appending(path: UUID().uuidString)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "FixtureProfile", withExtension: nil
        ))
        try files.copyItem(at: fixture, to: temporary)
        defer { try? files.removeItem(at: temporary) }

        var controller: LookupController?
        defer { controller = nil }
        var revision: UInt64 = 0
        let firstRead = UInt64.max - 10
        let secondRead = firstRead + 1
        var reads: [UInt64] = []
        var readSequences: [UInt64] = []
        var cancelled: [UInt64] = []
        var pickers: [UInt64] = []
        var recognition: [UInt64] = []
        var terminal: [UInt64] = []
        var sourceErrors: Set<String> = []
        weak var capturedImage: FixtureImage?
        let token = UInt64.max - 20
        let panel = LookupPanelController { _ in }
        let handlers = EffectHandlers { event in
            switch event {
            case let .selectionRead(id, result):
                XCTAssertEqual(result, .failed(failure: .unavailable))
                terminal.append(id)
            case let .areaCaptured(id, result, captureMs):
                guard case .failed(failure: .unavailable) = result else {
                    return XCTFail("Expected capture-specific unavailability")
                }
                XCTAssertNil(captureMs)
                terminal.append(id)
            case let .textRecognized(id, result, timing):
                XCTAssertEqual(result, .failed(failure: .unavailable))
                XCTAssertEqual(timing, Timing(captureMs: nil, recognitionMs: nil, childPeakRssBytes: nil))
                terminal.append(id)
            default:
                break
            }
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }

        let renderer = MainQueueRenderer { snapshot, effects, callbackOnMain in
            guard controller != nil else { return }
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertFalse(callbackOnMain)
            XCTAssertEqual(snapshot.revision, revision + 1)
            revision = snapshot.revision
            XCTAssertEqual(snapshot.permissions, Permissions(accessibility: .denied, screenRecording: .granted))
            XCTAssertEqual(snapshot.backTooltip, "Back (⌘[)")
            if let failure = snapshot.sourceFailure { sourceErrors.insert(failure) }
            for effect in effects {
                switch effect {
                case let .readSelection(id, sequence):
                    reads.append(id)
                    readSequences.append(sequence)
                    XCTAssertEqual(sequence, snapshot.readSequence)
                case let .cancel(id):
                    cancelled.append(id)
                case let .captureArea(id, sequence, activationToken):
                    pickers.append(id)
                    XCTAssertEqual(sequence, secondRead)
                    if activationToken == "fixture-image" {
                        let image = FixtureImage(token: token)
                        capturedImage = image
                        XCTAssertEqual(controller?.dispatch(event: .pickerStarted(id: id)), true)
                        XCTAssertEqual(controller?.dispatch(event: .areaCaptured(
                            id: id, result: .success(image: image), captureMs: 41
                        )), true)
                        terminal.append(id)
                        continue
                    }
                    XCTAssertEqual(activationToken, "fixture-unavailable")
                case let .recognize(id, image, language, sequence):
                    recognition.append(id)
                    XCTAssertEqual(language, .en)
                    XCTAssertEqual(sequence, secondRead)
                    XCTAssertEqual(image.identity(), token)
                    XCTAssertTrue((image as? FixtureImage) === capturedImage)
                default:
                    break
                }
                handlers.perform(effect, panel: panel)
            }
        }

        let hint = InstallHint(engine: nil, data: nil)
        controller = try LookupController.start(
            profile: Profile.fixture(at: temporary),
            capabilities: PlatformCapabilities(
                name: "Fixture", keyLocationHint: "Fixture key store", hasCapture: true, readBeforeShow: true,
                ocrLanguages: [.en], installHints: InstallHints(en: hint, es: hint, ca: hint, ru: hint),
                backShortcut: "⌘[", forwardShortcut: "⌘]"
            ),
            facts: StartupFacts(
                accessibility: .denied, screenRecording: .granted, key: .failed(failure: .missing),
                recording: false, release: "fixture-release", loginItem: nil, bindings: nil
            ),
            renderer: renderer
        )

        // Both presses reach Rust before the main queue runs either fallback.
        XCTAssertEqual(controller?.dispatch(event: .readPressed(sequence: firstRead)), true)
        XCTAssertEqual(controller?.dispatch(event: .readPressed(sequence: secondRead)), true)
        try await waitFor { reads.count == 2 && sourceErrors.count == 1 }
        XCTAssertEqual(readSequences, [firstRead, secondRead])
        XCTAssertEqual(cancelled, Array(reads.prefix(1)))
        XCTAssertEqual(terminal, reads)

        XCTAssertEqual(controller?.dispatch(event: .capturePressed(activationToken: "fixture-unavailable")), true)
        try await waitFor { pickers.count == 1 && sourceErrors.count == 2 }
        XCTAssertEqual(controller?.dispatch(event: .capturePressed(activationToken: "fixture-image")), true)
        try await waitFor { recognition.count == 1 && sourceErrors.count == 3 && capturedImage == nil }
        XCTAssertEqual(pickers.count, 2)
        XCTAssertEqual(terminal, reads + pickers + recognition)
        XCTAssertEqual(Set(terminal).count, terminal.count)
    }

    @MainActor
    func testShellHandlersReturnOneResultAndPublishAStoredKeyFirst() throws {
        let panel = LookupPanelController { _ in }
        let request = UInt64.max - 6
        let fixtureKey = "fixture-only"
        var events: [LookupEvent] = []
        let handlers = EffectHandlers(storeKey: { key in
            XCTAssertEqual(key, fixtureKey)
            return .success
        }) { events.append($0) }
        for effect: PanelEffect in [
            .chooseFile(id: request), .play(id: request + 1, path: Data([0x61, 0xff])),
            .storeKey(id: request + 2, key: fixtureKey), .setLoginItem(id: request + 3, on: true),
            .cancel(id: request + 2), .readLoginItem, .bindShortcuts, .configureShortcuts
        ] {
            handlers.perform(effect, panel: panel)
        }
        XCTAssertEqual(events.count, 8)
        guard events.count == 8 else { return }
        guard case let .fileChosen(fileId, file) = events[0],
              case let .played(playId, playback) = events[1],
              case let .keyChanged(.loaded(key)) = events[2],
              case let .keyStored(keyId, keyResult) = events[3],
              case let .loginItemSet(loginId, login, runnerMissing) = events[4],
              case let .loginItemRead(shown, readRunnerMissing) = events[5],
              case .shortcutChanged(state: .failed) = events[6],
              case .shortcutChanged(state: .configureAnswered) = events[7] else {
            return XCTFail("Expected one matching response per effect, with key change before store completion")
        }
        XCTAssertEqual(fileId, request)
        XCTAssertEqual(file, .failed(failure: .unavailable))
        XCTAssertEqual(playId, request + 1)
        guard case .failed(failure: .failed) = playback else { return XCTFail("Expected playback failure") }
        XCTAssertEqual(key, fixtureKey)
        XCTAssertEqual(keyId, request + 2)
        XCTAssertEqual(keyResult, .success)
        XCTAssertEqual(loginId, request + 3)
        XCTAssertEqual(login, .failed(failure: .unavailable))
        XCTAssertFalse(runnerMissing)
        XCTAssertEqual(shown, Profile.loginItemShown())
        XCTAssertFalse(readRunnerMissing)

        events.removeAll()
        EffectHandlers { events.append($0) }.perform(.storeKey(id: request, key: fixtureKey), panel: panel)
        XCTAssertEqual(events.count, 1)
        guard case let .keyStored(id, result)? = events.first else { return XCTFail("Expected key-store failure") }
        XCTAssertEqual(id, request)
        XCTAssertEqual(result, .failed(failure: .unavailable))
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), "Expected controller state before the deadline")
    }
}
