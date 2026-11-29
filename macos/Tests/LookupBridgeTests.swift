import AddictBridge
@testable import Addict
import AppKit
import XCTest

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
        var panelEffects: [PanelEffect] = []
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
            panelEffects.append(contentsOf: effects)
            effectFields.append(contentsOf: effects.map { _ in snapshot.fieldText })
        }

        var controller: LookupController? = try startLookup(
            in: Profile.fixture(at: temporary), renderer: renderer
        )
        defer {
            acceptingRenders = false
            controller = nil
        }

        let events: [LookupEvent] = [
            .reopened, .fieldEdited(text: "b", replaced: false),
            .fieldEdited(text: "ban", replaced: false), .fieldEdited(text: "bank", replaced: false),
            .fieldSubmitted, .dismissPressed, .panelClosed, .reopened
        ]
        for event in events {
            XCTAssertEqual(controller?.dispatch(event: event), true)
        }

        let expectedEffects: [PanelEffect] = [.showPanel, .hidePanel, .showPanel]
        let definition = "the ground alongside a river"
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        // Yield to NSApplication's main run loop so DispatchQueue.main drains on the real main thread.
        while clock.now < deadline {
            if panelEffects.count >= expectedEffects.count,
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
    }
}
