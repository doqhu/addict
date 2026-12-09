import AddictBridge
import Foundation

@MainActor
final class CaptureCoordinator {
    typealias ShowPicker = @MainActor (@escaping @MainActor (CaptureRegion?) -> Void) -> (any CapturePicking)?

    private let screenRecordingPreflight: @MainActor () -> Bool
    private let showPicker: ShowPicker
    private let capturer: any AreaCapturing
    private let recognizer: any TextRecognizing
    private let dispatch: (LookupEvent) -> Void

    // Effects and adapter completions both arrive on the main actor.
    private var capture: (id: UInt64, picker: (any CapturePicking)?, onNoPermission: (UInt64) -> Void)?
    private var recognition: (id: UInt64, started: DispatchTime)?

    init(screenRecordingPreflight: @escaping @MainActor () -> Bool,
         showPicker: @escaping ShowPicker = CaptureOverlay.show,
         capturer: any AreaCapturing, recognizer: any TextRecognizing,
         dispatch: @escaping (LookupEvent) -> Void) {
        self.screenRecordingPreflight = screenRecordingPreflight
        self.showPicker = showPicker
        self.capturer = capturer
        self.recognizer = recognizer
        self.dispatch = dispatch
    }

    nonisolated deinit {}

    func captureArea(id: UInt64, onNoPermission: @escaping (UInt64) -> Void = { _ in }) {
        if let capture { cancel(id: capture.id) }
        capture = (id, nil, onNoPermission)
        guard screenRecordingPreflight() else {
            finishCapture(id: id, result: .failed(failure: .noPermission))
            return
        }
        guard let picker = showPicker({ [weak self] region in self?.picked(region, id: id) }) else {
            finishCapture(id: id, result: .failed(failure: .failed(detail: "no display under the pointer")))
            return
        }
        capture?.picker = picker
        dispatch(.pickerStarted(id: id))
    }

    private func picked(_ region: CaptureRegion?, id: UInt64) {
        guard capture?.id == id, let picker = capture?.picker else { return }
        guard let region else {
            finishCapture(id: id, result: .failed(failure: .cancelled))
            return
        }
        let started = DispatchTime.now()
        capture?.picker = nil
        picker.close()
        capturer.capture(region) { [weak self] result in
            self?.finishCapture(id: id, result: result, captureMs: Self.elapsed(since: started))
        }
    }

    func recognize(id: UInt64, image: any ForeignImage, language: Language) {
        if let recognition { cancel(id: recognition.id) }
        recognition = (id, .now())
        guard let image = image as? CapturedImage else {
            finishRecognition(id: id, result: .failed(failure: .noImage))
            return
        }
        recognizer.recognize(id: id, image: image, language: language) { [weak self] result in
            self?.finishRecognition(id: id, result: result)
        }
    }

    func cancel(id: UInt64) {
        finishCapture(id: id, result: .failed(failure: .cancelled))
        finishRecognition(id: id, result: .failed(failure: .cancelled), cancelWork: true)
    }

    private func finishCapture(id: UInt64, result: CaptureResult, captureMs: UInt64? = nil) {
        guard let active = capture, active.id == id else { return }
        capture = nil
        active.picker?.close()
        if case .failed(failure: .noPermission) = result { active.onNoPermission(id) }
        dispatch(.areaCaptured(id: id, result: result, captureMs: captureMs))
    }

    private func finishRecognition(id: UInt64, result: RecognizeResult, cancelWork: Bool = false) {
        guard let active = recognition, active.id == id else { return }
        recognition = nil
        if cancelWork { recognizer.cancel(id: id) }
        dispatch(.textRecognized(id: id, result: result,
                                 timing: Timing(captureMs: nil, recognitionMs: Self.elapsed(since: active.started),
                                                childPeakRssBytes: nil)))
    }

    private static func elapsed(since start: DispatchTime) -> UInt64 {
        (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    }
}
