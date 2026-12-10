import AddictBridge
import CoreGraphics
import Foundation
import os
import Synchronization
private import TesseractC

final class TesseractRecognizer: TextRecognizing {
    private nonisolated final class Job: Sendable {
        let cancelled = Atomic(false)
        let pendingPixels: OSAllocatedUnfairLock<CGImage?>
        let onCancelCheck: (@Sendable () -> Void)?

        init(pixels: CGImage, onCancelCheck: (@Sendable () -> Void)?) {
            pendingPixels = OSAllocatedUnfairLock(initialState: pixels)
            self.onCancelCheck = onCancelCheck
        }
    }

    private struct Work {
        let job: Job
        let completion: @MainActor (RecognizeResult) -> Void
    }

    private let queue = DispatchQueue(label: "io.github.doqhu.Addict.Tesseract", qos: .userInitiated)
    private let tessdata: URL?
    private let onCancelCheck: (@Sendable () -> Void)?
    private var outstanding: [UInt64: Work] = [:]

    init(tessdata: URL? = Bundle.main.resourceURL?.appending(path: "tessdata", directoryHint: .isDirectory),
         onCancelCheck: (@Sendable () -> Void)? = nil) {
        self.tessdata = tessdata
        self.onCancelCheck = onCancelCheck
    }

    nonisolated deinit {}

    func recognize(id: UInt64, image: CapturedImage, language: Language,
                   completion: @escaping @MainActor (RecognizeResult) -> Void) {
        guard language == .ca else {
            completion(.failed(failure: .languageMissing))
            return
        }
        let job = Job(pixels: image.pixels, onCancelCheck: onCancelCheck)
        let scale = image.scale
        outstanding[id] = Work(job: job, completion: completion)
        queue.async { [weak self, tessdata] in
            let pixels = job.pendingPixels.withLock { pixels in
                defer { pixels = nil }
                return pixels
            }
            guard let pixels, !job.cancelled.load(ordering: .relaxed) else { return }
            let result = Self.recognize(pixels, scale: scale, tessdata: tessdata, job: job)
            DispatchQueue.main.async { [weak self] in
                self?.outstanding.removeValue(forKey: id)?.completion(result)
            }
        }
    }

    func cancel(id: UInt64) {
        guard let work = outstanding.removeValue(forKey: id) else { return }
        work.job.cancelled.store(true, ordering: .relaxed)
        work.job.pendingPixels.withLock { $0 = nil }
        work.completion(.failed(failure: .cancelled))
    }

    private nonisolated static func recognize(_ pixels: CGImage, scale: CGFloat,
                                              tessdata: URL?, job: Job) -> RecognizeResult {
        autoreleasepool {
            guard let api = TessBaseAPICreate() else {
                return .failed(failure: .failed(detail: "could not create the Catalan OCR engine"))
            }
            defer {
                TessBaseAPIEnd(api)
                TessBaseAPIDelete(api)
            }
            guard let tessdata, TessBaseAPIInit2(api, tessdata.path, "Latin", OEM_LSTM_ONLY) == 0 else {
                return .failed(failure: .failed(detail: "the Catalan OCR data could not be loaded"))
            }
            guard !job.cancelled.load(ordering: .relaxed) else { return .failed(failure: .cancelled) }
            // Double the pixels for small diacritics, up to the Linux OCR limit.
            let shouldUpscale = pixels.width <= 4_000_000 / 4 / pixels.height
            let preparedImage = shouldUpscale ? upscaledForOCR(pixels, scale: 1) : pixels
            guard let image = preparedImage,
                  let gray = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                       bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                       bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let bytes = gray.data?.assumingMemoryBound(to: UInt8.self),
                  let width = Int32(exactly: gray.width), let height = Int32(exactly: gray.height),
                  let stride = Int32(exactly: gray.bytesPerRow) else {
                return .failed(failure: .failed(detail: "could not prepare the captured image"))
            }
            let bounds = CGRect(x: 0, y: 0, width: gray.width, height: gray.height)
            gray.setFillColor(gray: 1, alpha: 1)
            gray.fill(bounds)
            gray.draw(image, in: bounds)
            TessBaseAPISetPageSegMode(api, PSM_SINGLE_BLOCK)
            // SetImage copies the grayscale buffer into Tesseract's own image.
            withExtendedLifetime(gray) {
                TessBaseAPISetImage(api, bytes, width, height, 1, stride)
            }
            let sourceResolution = 72 * scale * (shouldUpscale ? 2 : 1)
            TessBaseAPISetSourceResolution(api, Int32(sourceResolution.rounded()))

            guard let monitor = TessMonitorCreate() else {
                return .failed(failure: .failed(detail: "could not monitor Catalan OCR"))
            }
            defer { TessMonitorDelete(monitor) }
            TessMonitorSetCancelThis(monitor, Unmanaged.passUnretained(job).toOpaque())
            TessMonitorSetCancelFunc(monitor) { context, _ in
                guard let context else { return false }
                let job = Unmanaged<Job>.fromOpaque(context).takeUnretainedValue()
                job.onCancelCheck?()
                return job.cancelled.load(ordering: .relaxed)
            }
            let status = TessBaseAPIRecognize(api, monitor)
            if job.cancelled.load(ordering: .relaxed) { return .failed(failure: .cancelled) }
            guard status == 0, let utf8 = TessBaseAPIGetUTF8Text(api) else {
                return .failed(failure: .failed(detail: "could not recognize Catalan text"))
            }
            defer { TessDeleteText(utf8) }
            let text = repairCatalanMiddleDots(in: String(cString: utf8))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? .failed(failure: .empty) : .success(text: text)
        }
    }

    nonisolated static func repairCatalanMiddleDots(in text: String) -> String {
        text.replacingOccurrences(of: #"(?<=\p{L})([lL])-([lL])(?=\p{L})"#,
                                  with: "$1·$2", options: .regularExpression)
    }
}
