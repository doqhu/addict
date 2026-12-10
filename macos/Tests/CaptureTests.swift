import AddictBridge
@testable import Addict
import AppKit
import CoreText
import os
import XCTest

@MainActor
final class FakePicker: CapturePicking {
    var closeCount = 0
    nonisolated deinit {}

    func close() { closeCount += 1 }
}

@MainActor
final class FakeCapturer: AreaCapturing {
    var region: CaptureRegion?
    var complete: (@MainActor (CaptureResult) -> Void)?

    nonisolated deinit {}

    func capture(_ region: CaptureRegion, completion: @escaping @MainActor (CaptureResult) -> Void) {
        self.region = region
        complete = completion
    }
}

@MainActor
private final class FakeRecognizer: TextRecognizing {
    var requested: UInt64?
    var cancelled: [UInt64] = []
    var complete: (@MainActor (RecognizeResult) -> Void)?

    nonisolated deinit {}

    func recognize(id: UInt64, image: CapturedImage, language: Language,
                   completion: @escaping @MainActor (RecognizeResult) -> Void) {
        requested = id
        complete = completion
    }

    func cancel(id: UInt64) {
        cancelled.append(id)
        complete?(.failed(failure: .cancelled))
    }
}

@MainActor
private final class CaptureHarness {
    let probe = FakePermissionProbe()
    let picker = FakePicker()
    let capturer = FakeCapturer()
    let recognizer = FakeRecognizer()
    var select: (@MainActor (CaptureRegion?) -> Void)?
    var events: [LookupEvent] = []
    var denied: [UInt64] = []
    lazy var coordinator = CaptureCoordinator(
        screenRecordingPreflight: probe.screenRecordingPreflight,
        showPicker: { [unowned self] select in
            self.select = select
            return picker
        },
        capturer: capturer, recognizer: recognizer,
        dispatch: { [unowned self] event in
            if case let .areaCaptured(id, .failed(failure: .noPermission), _) = event {
                XCTAssertEqual(denied, [id], "Record the denial before dispatching it")
            }
            events.append(event)
        }
    )

    init(granted: Bool = true) { probe.screen = granted }

    nonisolated deinit {}

    func captureArea(id: UInt64) {
        coordinator.captureArea(id: id) { [unowned self] in denied.append($0) }
    }
}

final class CaptureTests: XCTestCase {
    @MainActor
    private let region = CaptureRegion(displayID: 2, displayFrame: CGRect(x: -1600, y: 460, width: 1600, height: 900),
                                       scale: 2, rect: CGRect(x: -1595, y: 1308, width: 120, height: 48))

    @MainActor
    func testPreflightDenialDoesNotOpenPickerOrRequestPermission() {
        let harness = CaptureHarness(granted: false)
        harness.captureArea(id: 1)
        XCTAssertNil(harness.select)
        XCTAssertNil(harness.capturer.region)
        XCTAssertEqual(harness.probe.screenRequests, 0)
        XCTAssertEqual(harness.events.count, 1)
        guard case .areaCaptured(id: 1, result: .failed(failure: .noPermission), captureMs: nil) = harness.events.first else {
            return XCTFail("Expected permission denial")
        }
    }

    @MainActor
    func testNilScreenshotIsPermissionDenialAfterPickerStarts() {
        let harness = CaptureHarness()
        harness.captureArea(id: 1)
        guard case .pickerStarted(id: 1) = harness.events.first else {
            return XCTFail("Expected PickerStarted")
        }
        harness.select?(region)
        XCTAssertEqual(harness.picker.closeCount, 1)
        harness.capturer.complete?(ScreenCapturer.result(image: nil, error: nil, scale: region.scale))
        harness.capturer.complete?(.failed(failure: .noPermission))
        XCTAssertEqual(harness.denied, [1])
        XCTAssertEqual(harness.events.count, 2)
        guard case .areaCaptured(id: 1, result: .failed(failure: .noPermission), captureMs: .some) = harness.events.last else {
            return XCTFail("Expected permission denial and capture timing")
        }
    }

    @MainActor
    func testPickerEscapeAndClickCancel() throws {
        for click in [false, true] {
            let frame = CGRect(x: 120, y: 240, width: 320, height: 200)
            let probe = FakePermissionProbe()
            probe.screen = true
            var events: [LookupEvent] = []
            var window: CaptureOverlay?
            let coordinator = CaptureCoordinator(
                screenRecordingPreflight: probe.screenRecordingPreflight,
                showPicker: { select in
                    let picker = CaptureOverlay(frame: frame) { rect in
                        XCTAssertNil(rect)
                        select(nil)
                    }
                    window = picker
                    return picker
                },
                capturer: FakeCapturer(), recognizer: FakeRecognizer(), dispatch: { events.append($0) }
            )
            coordinator.captureArea(id: 1)
            let overlay = try XCTUnwrap(window)
            if click {
                let picker = try XCTUnwrap(overlay.contentView)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try XCTUnwrap(NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: 12, y: 12), modifierFlags: [], timestamp: 0,
                        windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                    ))
                    if type == .leftMouseDown { picker.mouseDown(with: event) } else { picker.mouseUp(with: event) }
                }
            } else {
                overlay.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: overlay.windowNumber, context: nil, characters: "\u{1B}",
                    charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
                )))
            }
            XCTAssertEqual(events.count, 2)
            guard case .areaCaptured(id: 1, result: .failed(failure: .cancelled), captureMs: nil) = events.last else {
                return XCTFail("Expected one cancellation")
            }
        }
    }

    @MainActor
    func testCancelClosesOpenPickerOnceAndIgnoresLateInput() {
        let harness = CaptureHarness()
        harness.coordinator.captureArea(id: 1)
        harness.coordinator.cancel(id: 1)
        harness.coordinator.cancel(id: 1)
        harness.select?(region)
        XCTAssertEqual(harness.picker.closeCount, 1)
        XCTAssertNil(harness.capturer.region)
        XCTAssertEqual(harness.events.count, 2)
        guard case .areaCaptured(id: 1, result: .failed(failure: .cancelled), captureMs: nil) = harness.events.last else {
            return XCTFail("Expected one cancellation")
        }
    }

    @MainActor
    func testCancelAfterReleaseIgnoresLateScreenshot() throws {
        let harness = CaptureHarness()
        harness.captureArea(id: 1)
        harness.select?(region)
        harness.coordinator.cancel(id: 1)
        let pixels = try makeImage()
        harness.capturer.complete?(ScreenCapturer.result(image: pixels, error: nil, scale: region.scale))
        harness.capturer.complete?(.failed(failure: .noPermission))
        XCTAssertEqual(harness.picker.closeCount, 1)
        XCTAssertTrue(harness.denied.isEmpty)
        XCTAssertEqual(harness.events.count, 2)
        guard case .areaCaptured(id: 1, result: .failed(failure: .cancelled), captureMs: nil) = harness.events.last else {
            return XCTFail("Expected the late image to be discarded")
        }
    }

    @MainActor
    func testCancelRecognitionIgnoresLateText() throws {
        let harness = CaptureHarness()
        let image = CapturedImage(pixels: try makeImage(), scale: 1)
        harness.coordinator.recognize(id: 2, image: image, language: .es)
        XCTAssertEqual(harness.recognizer.requested, 2)
        harness.coordinator.cancel(id: 2)
        harness.recognizer.complete?(.success(text: "texto"))
        harness.coordinator.cancel(id: 2)
        XCTAssertEqual(harness.recognizer.cancelled, [2])
        XCTAssertEqual(harness.events.count, 1)
        guard case let .textRecognized(id: 2, result: .failed(failure: .cancelled), timing: timing) = harness.events.first else {
            return XCTFail("Expected one recognition cancellation")
        }
        XCTAssertNil(timing.captureMs)
        XCTAssertNotNil(timing.recognitionMs)
        XCTAssertNil(timing.childPeakRssBytes)
    }

    @MainActor
    func testRetinaRegionUsesDisplayLocalCoordinatesAndBackingPixels() throws {
        let harness = CaptureHarness()
        harness.coordinator.captureArea(id: 1)
        harness.select?(region)
        let selected = try XCTUnwrap(harness.capturer.region)
        XCTAssertEqual(selected.displayID, 2)
        XCTAssertEqual(selected.sourceRect, CGRect(x: 5, y: 4, width: 120, height: 48))
        XCTAssertEqual(selected.pixelWidth, 240)
        XCTAssertEqual(selected.pixelHeight, 96)
        let pixels = try makeImage(width: selected.pixelWidth, height: selected.pixelHeight)
        harness.capturer.complete?(ScreenCapturer.result(image: pixels, error: nil, scale: selected.scale))
        guard case let .areaCaptured(id: 1, result: .success(image: image), captureMs: .some) = harness.events.last else {
            return XCTFail("Expected backing-scale capture")
        }
        let captured = try XCTUnwrap(image as? CapturedImage)
        XCTAssertTrue(captured.pixels === pixels)
        XCTAssertEqual(captured.scale, 2)
        let next = CapturedImage(pixels: pixels, scale: 2)
        XCTAssertGreaterThan(next.identity(), captured.identity())
    }

    @MainActor
    func testVisionEmptyAndUnsupportedLanguage() async throws {
        let pixels = try makeImage()
        let image = CapturedImage(pixels: pixels, scale: 1)
        let recognizer = TextRecognizer()
        let empty = await recognize(image, language: .es, using: recognizer)
        XCTAssertEqual(empty, .failed(failure: .empty))
        let unsupported = await recognize(image, language: .ca, using: recognizer)
        XCTAssertEqual(unsupported, .failed(failure: .languageMissing))
    }

    @MainActor
    func testVisionReadsUpscaledRussianSystemFontSample() async throws {
        let expected = "Съешь же ещё этих мягких французских булок, да выпей чаю. Широкая электрификация южных губерний даст мощный толчок."
        // Same system font, line width and padding as the E3b one-times probe.
        let text = NSAttributedString(string: expected, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black
        ])
        let bounds = text.boundingRect(with: CGSize(width: 14 * 30, height: 4000), options: [.usesLineFragmentOrigin])
        let context = try imageContext(width: Int(bounds.width + 40), height: Int(bounds.height + 40))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        text.draw(with: CGRect(x: 20, y: 20, width: bounds.width, height: bounds.height),
                  options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
        let pixels = try XCTUnwrap(context.makeImage())
        let upscaled = try XCTUnwrap(upscaledForOCR(pixels, scale: 1))
        XCTAssertEqual(upscaled.width, pixels.width * 2)
        XCTAssertEqual(upscaled.height, pixels.height * 2)
        let result = await recognize(CapturedImage(pixels: pixels, scale: 1), language: .ru, using: RoutingRecognizer())
        guard case let .success(text) = result else { return XCTFail("Expected Russian text, received \(result)") }
        // The probe compares the text with its rendered line wrap replaced by a space.
        XCTAssertEqual(text.replacingOccurrences(of: "\n", with: " "), expected)
    }

    @MainActor
    func testRoutingRecognizerReadsCatalanProbeAtRetinaScale() async throws {
        let result = await recognize(try catalanProbe(), language: .ca, using: RoutingRecognizer())
        guard case let .success(text) = result else { return XCTFail("Expected Catalan text, received \(result)") }
        let delimiters = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
            .subtracting(CharacterSet(charactersIn: "·"))
        let words = text.components(separatedBy: delimiters)
        for expected in ["col·locar", "aquarel·les", "il·lusió", "àvia", "veïns"] {
            XCTAssertTrue(words.contains(expected), "Missing \(expected) in \(text)")
        }
    }

    func testTesseractRepairsCatalanMiddleDotsBetweenLetters() {
        let input = "col-locar i aquarel-les, il-lusió i él-là. a - l, l-l, l-lo, al-l, 1l-la, al-l2 i col·locar."
        let expected = "col·locar i aquarel·les, il·lusió i él·là. a - l, l-l, l-lo, al-l, 1l-la, al-l2 i col·locar."
        XCTAssertEqual(TesseractRecognizer.repairCatalanMiddleDots(in: input), expected)
        let uppercase = "COL-LOCAR, AL-LEGACIÓ, coL-locar, col-Locar i L-L."
        XCTAssertEqual(TesseractRecognizer.repairCatalanMiddleDots(in: uppercase),
                       "COL·LOCAR, AL·LEGACIÓ, coL·locar, col·Locar i L-L.")
    }

    @MainActor
    func testTesseractEmptyAndMissingLatinData() async throws {
        let blank = CapturedImage(pixels: try makeImage(), scale: 2)
        let empty = await recognize(blank, language: .ca, using: TesseractRecognizer())
        XCTAssertEqual(empty, .failed(failure: .empty))

        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let missing = await recognize(blank, language: .ca, using: TesseractRecognizer(tessdata: directory))
        XCTAssertEqual(missing, .failed(failure: .failed(detail: "the Catalan OCR data could not be loaded")))
    }

    @MainActor
    func testTesseractCancelsOnceWhileTheMonitorIsRunning() async throws {
        let image = try catalanProbe()
        let blank = CapturedImage(pixels: try makeImage(), scale: 2)
        let checkingCancellation = OSAllocatedUnfairLock(initialState: false)
        let resumeMonitor = DispatchSemaphore(value: 0)
        let recognizer = TesseractRecognizer(onCancelCheck: {
            let firstCheck = checkingCancellation.withLock { checking in
                defer { checking = true }
                return !checking
            }
            guard firstCheck else { return }
            _ = resumeMonitor.wait(timeout: .now() + 10)
        })
        var results: [RecognizeResult] = []
        recognizer.recognize(id: 2, image: image, language: .ca) { results.append($0) }
        do {
            defer { resumeMonitor.signal() }
            try await waitFor { checkingCancellation.withLock { $0 } }
            recognizer.cancel(id: 2)
            recognizer.cancel(id: 2)
        }
        // A subsequent job finishes after the cancelled job leaves the serial queue.
        let empty = await recognize(blank, language: .ca, using: recognizer)
        XCTAssertEqual(empty, .failed(failure: .empty))
        XCTAssertEqual(results, [.failed(failure: .cancelled)])
    }

    @MainActor
    func testCatalanOCRCapabilityAndCredits() throws {
        XCTAssertEqual(Profile.capabilities.ocrLanguages, [.en, .es, .ru, .ca])
        let ocr = try XCTUnwrap(aboutInfo().sections.first { $0.title == "OCR" })
        XCTAssertTrue(ocr.rows.contains { $0.name == "tessdata" && $0.license == "Apache-2.0" })
        XCTAssertTrue(ocr.rows.contains {
            $0.credit.contains("Tesseract") && $0.credit.contains("Leptonica") &&
            $0.license.contains("Apache-2.0") && $0.license.contains("BSD-2-Clause")
        })
    }

    @MainActor
    func testControllerReleasesCapturedImageWithoutWritingItToDisk() async throws {
        let files = FileManager.default
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FixtureProfile", withExtension: nil))
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.copyItem(at: fixture, to: root)
        let profile = Profile.fixture(at: root)
        let appCache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appending(path: "addict")
        let directories = [root, appCache]
        let probe = FakePermissionProbe()
        probe.screen = true
        let picker = FakePicker()
        let capturer = FakeCapturer()
        let recognizer = RoutingRecognizer()
        var select: (@MainActor (CaptureRegion?) -> Void)?
        weak var captured: CapturedImage?
        var controller: LookupController?
        defer {
            controller = nil
            try? files.removeItem(at: root)
        }
        var ready = false
        var receivedImage = false
        var reportedEmpty = false
        let coordinator = CaptureCoordinator(
            screenRecordingPreflight: probe.screenRecordingPreflight,
            showPicker: { select = $0; return picker },
            capturer: capturer, recognizer: recognizer,
            dispatch: { XCTAssertEqual(controller?.dispatch(event: $0), true) }
        )
        controller = try startLookup(in: profile, keyStore: FakeKeyStore(), renderer: MainQueueRenderer { view, effects, _ in
            ready = view.settings.languagesRead && view.downloads.indexes != nil && view.settings.reading == .ca
            reportedEmpty = view.sourceFailure == "No text was recognized."
            for effect in effects {
                switch effect {
                case let .captureArea(id, _, _):
                    coordinator.captureArea(id: id)
                case let .recognize(id, image, language, _):
                    XCTAssertEqual(language, .ca)
                    receivedImage = (image as? CapturedImage) === captured && captured != nil
                    coordinator.recognize(id: id, image: image, language: language)
                default: break
                }
            }
        })
        XCTAssertEqual(controller?.dispatch(event: .readingChosen(language: .ca)), true)
        try await waitFor { ready }
        let before = regularFiles(in: directories)
        XCTAssertEqual(controller?.dispatch(event: .capturePressed(activationToken: nil)), true)
        try await waitFor { select != nil }
        select?(region)
        do {
            let image = CapturedImage(pixels: try makeImage(), scale: 2)
            captured = image
            capturer.complete?(.success(image: image))
        }
        try await waitFor { captured == nil && reportedEmpty }
        XCTAssertTrue(receivedImage)
        XCTAssertTrue(regularFiles(in: directories).subtracting(before).isEmpty)
    }

    @MainActor
    private func catalanProbe() throws -> CapturedImage {
        // The three Catalan paragraphs in the spike's OCR page use the system
        // font at 11, 12 and 13 px, six-point gaps and a 640-point line width.
        let paragraphs: [(String, CGFloat)] = [
            ("L'àvia va col·locar la cistella al costat de la finestra. Això és més difícil del que sembla: el nen té pinzells i aquarel·les, però no troba el paper.", 11),
            ("Els veïns de Girona varen celebrar la festa major amb castells, sardanes i una cercavila plena d'il·lusió; ningú no volgué marxar abans de les dues.", 12),
            ("Fa una setmana vaig llegir un article sobre la intel·ligència artificial i els seus perills.", 13),
        ]
        let width: CGFloat = 640
        let padding: CGFloat = 24
        let context = try imageContext(width: Int(2 * (width + 2 * padding)), height: 280)
        context.scaleBy(x: 2, y: 2)
        var top: CGFloat = 140 - padding
        for (paragraph, size) in paragraphs {
            let attributed = NSAttributedString(string: paragraph, attributes: [
                .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black
            ])
            let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
            let range = CFRange(location: 0, length: 0)
            let measured = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, range, nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil
            )
            let height = ceil(measured.height)
            let path = CGPath(rect: CGRect(x: padding, y: top - height, width: width, height: height), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(framesetter, range, path, nil), context)
            top -= height + 6
        }
        return CapturedImage(pixels: try XCTUnwrap(context.makeImage()), scale: 2)
    }

    @MainActor
    private func recognize(_ image: CapturedImage, language: Language,
                           using recognizer: any TextRecognizing) async -> RecognizeResult {
        await withCheckedContinuation { continuation in
            recognizer.recognize(id: 1, image: image, language: language) { continuation.resume(returning: $0) }
        }
    }

    private func makeImage(width: Int = 100, height: Int = 50) throws -> CGImage {
        try XCTUnwrap(imageContext(width: width, height: height).makeImage())
    }

    private func imageContext(width: Int, height: Int) throws -> CGContext {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private func regularFiles(in directories: [URL]) -> Set<String> {
        Set(directories.flatMap { directory in
            let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            return (entries?.allObjects as? [URL] ?? []).compactMap { url in
                (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true ? url.path : nil
            }
        })
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), "Expected controller state before the deadline")
    }
}
