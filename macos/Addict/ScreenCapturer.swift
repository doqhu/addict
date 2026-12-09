import AddictBridge
import CoreGraphics
import ScreenCaptureKit

nonisolated struct CaptureRegion: Sendable {
    let displayID: CGDirectDisplayID
    let displayFrame: CGRect
    let scale: CGFloat
    let rect: CGRect

    // AppKit gives global coordinates from the bottom left. ScreenCaptureKit
    // takes points relative to the selected display's top left.
    var sourceRect: CGRect {
        CGRect(x: rect.minX - displayFrame.minX, y: displayFrame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    var pixelWidth: Int { max(1, Int((rect.width * scale).rounded())) }
    var pixelHeight: Int { max(1, Int((rect.height * scale).rounded())) }
}

@MainActor
protocol AreaCapturing {
    func capture(_ region: CaptureRegion, completion: @escaping @MainActor (CaptureResult) -> Void)
}

struct ScreenCapturer: AreaCapturing {
    func capture(_ region: CaptureRegion, completion: @escaping @MainActor (CaptureResult) -> Void) {
        let processID = ProcessInfo.processInfo.processIdentifier
        let finish: @Sendable (CaptureResult) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        Self.takeScreenshot(of: region, excluding: processID, finish: finish)
    }

    private nonisolated static func takeScreenshot(
        of region: CaptureRegion, excluding processID: pid_t, finish: @escaping @Sendable (CaptureResult) -> Void
    ) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, error in
            guard error == nil, let content else {
                finish(.failed(failure: .noPermission))
                return
            }
            guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
                finish(.failed(failure: .failed(detail: "the selected display is no longer available")))
                return
            }
            let excluded = content.applications.filter { $0.processID == processID }
            let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = region.sourceRect
            configuration.width = region.pixelWidth
            configuration.height = region.pixelHeight
            configuration.showsCursor = false
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                finish(Self.result(image: image, error: error, scale: region.scale))
            }
        }
    }

    nonisolated static func result(image: CGImage?, error: Error?, scale: CGFloat) -> CaptureResult {
        if let error { return .failed(failure: .failed(detail: error.localizedDescription)) }
        guard let image else { return .failed(failure: .noPermission) }
        return .success(image: CapturedImage(pixels: image, scale: scale))
    }
}

nonisolated func upscaledForOCR(_ image: CGImage, scale: CGFloat) -> CGImage? {
    guard scale < 2 else { return image }
    let width = Int((CGFloat(image.width) * 2 / scale).rounded(.up))
    let height = Int((CGFloat(image.height) * 2 / scale).rounded(.up))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
}
