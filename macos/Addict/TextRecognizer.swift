import AddictBridge
import CoreGraphics
import os
import Vision

@MainActor
protocol TextRecognizing {
    func recognize(id: UInt64, image: CapturedImage, language: Language,
                   completion: @escaping @MainActor (RecognizeResult) -> Void)
    func cancel(id: UInt64)
}

final class RoutingRecognizer: TextRecognizing {
    private let vision = TextRecognizer()
    private let tesseract = TesseractRecognizer()

    nonisolated deinit {}

    func recognize(id: UInt64, image: CapturedImage, language: Language,
                   completion: @escaping @MainActor (RecognizeResult) -> Void) {
        let recognizer: any TextRecognizing = language == .ca ? tesseract : vision
        recognizer.recognize(id: id, image: image, language: language, completion: completion)
    }

    func cancel(id: UInt64) {
        tesseract.cancel(id: id)
        vision.cancel(id: id)
    }
}

final class TextRecognizer: TextRecognizing {
    private let queue = DispatchQueue(label: "io.github.doqhu.Addict.Recognition", qos: .userInitiated)
    private struct Work {
        let request: VNRecognizeTextRequest
        let pendingPixels: OSAllocatedUnfairLock<CGImage?>
        let completion: @MainActor (RecognizeResult) -> Void
    }
    private var outstanding: [UInt64: Work] = [:]

    nonisolated deinit {}

    func recognize(id: UInt64, image: CapturedImage, language: Language,
                   completion: @escaping @MainActor (RecognizeResult) -> Void) {
        let locale: String? = switch language {
        case .en: "en-US"
        case .es: "es-ES"
        case .ru: "ru-RU"
        case .ca: nil
        }
        guard let locale else {
            completion(.failed(failure: .languageMissing))
            return
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [locale]

        let scale = image.scale
        // The queue owns only the pixels it needs. A queued job drops them
        // immediately on cancellation, and never holds the bridge image.
        let pendingPixels = OSAllocatedUnfairLock<CGImage?>(initialState: image.pixels)
        outstanding[id] = Work(request: request, pendingPixels: pendingPixels, completion: completion)
        queue.async { [weak self] in
            let pixels = pendingPixels.withLock { pixels in
                defer { pixels = nil }
                return pixels
            }
            guard let pixels else { return }
            let result = Self.recognize(pixels, scale: scale, request: request)
            DispatchQueue.main.async { [weak self] in
                self?.outstanding.removeValue(forKey: id)?.completion(result)
            }
        }
    }

    func cancel(id: UInt64) {
        guard let work = outstanding.removeValue(forKey: id) else { return }
        work.pendingPixels.withLock { $0 = nil }
        work.request.cancel()
        work.completion(.failed(failure: .cancelled))
    }

    private nonisolated static func recognize(_ pixels: CGImage, scale: CGFloat,
                                              request: VNRecognizeTextRequest) -> RecognizeResult {
        autoreleasepool {
            guard let image = upscaledForOCR(pixels, scale: scale) else {
                return .failed(failure: .failed(detail: "could not upscale the captured image"))
            }
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let text = lines.joined(separator: "\n")
                return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? .failed(failure: .empty) : .success(text: text)
            } catch {
                return .failed(failure: .failed(detail: error.localizedDescription))
            }
        }
    }
}
