import AddictBridge
import AVFoundation
import Foundation

@MainActor
final class PlaybackAdapter {
    private let dispatch: (LookupEvent) -> Void
    private var active: Request?

    private final class Request {
        let id: UInt64
        let item: AVPlayerItem
        let player: AVPlayer
        var status: NSKeyValueObservation?
        var observers: [NSObjectProtocol] = []
        var loadTimeout: Task<Void, Never>?

        init(id: UInt64, url: URL) {
            self.id = id
            item = AVPlayerItem(url: url)
            player = AVPlayer(playerItem: item)
        }

        nonisolated deinit {}

        func stop() {
            player.pause()
            status?.invalidate()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            loadTimeout?.cancel()
        }
    }

    init(dispatch: @escaping (LookupEvent) -> Void) {
        self.dispatch = dispatch
    }

    // The shell owns all active work on the main actor. Destruction does not
    // need an executor hop, including on the macOS 15 Swift runtime.
    nonisolated deinit {}

    func play(id: UInt64, path: Data) {
        guard active?.id != id else { return }
        if let active { cancel(id: active.id) }
        guard let url = Self.fileURL(path) else {
            dispatch(.played(id: id, result: .failed(failure: .failed(detail: "Invalid audio path"))))
            return
        }

        let request = Request(id: id, url: url)
        active = request
        let center = NotificationCenter.default
        request.observers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                               object: request.item, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.finish(id, with: .success) }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                               object: request.item, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                DispatchQueue.main.async { [weak self] in self?.fail(id, error: error) }
            },
        ]
        request.status = request.item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.statusChanged(id) }
        }
        request.loadTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            self?.fail(id, error: nil)
        }
        request.player.play()
    }

    func cancel(id: UInt64) {
        finish(id, with: .failed(failure: .cancelled))
    }

    private func statusChanged(_ id: UInt64) {
        guard let request = active, request.id == id else { return }
        switch request.item.status {
        case .readyToPlay:
            request.loadTimeout?.cancel()
        case .failed:
            fail(id, error: request.item.error as NSError?)
        case .unknown:
            break
        @unknown default:
            fail(id, error: nil)
        }
    }

    private func fail(_ id: UInt64, error: NSError?) {
        var cause = error
        while let current = cause {
            if current.domain == NSURLErrorDomain,
               [NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed,
                NSURLErrorNotConnectedToInternet].contains(current.code) {
                finish(id, with: .failed(failure: .network))
                return
            }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        let detail = error.map { "\($0.domain) \($0.code)" } ?? "Audio did not load"
        finish(id, with: .failed(failure: .failed(detail: detail)))
    }

    private func finish(_ id: UInt64, with result: PlaybackResult) {
        guard let request = active, request.id == id else { return }
        active = nil
        request.stop()
        dispatch(.played(id: id, result: result))
    }

    private static func fileURL(_ path: Data) -> URL? {
        // The bridge passes the raw filesystem bytes of the shared cache path.
        guard path.first == UInt8(ascii: "/"), !path.contains(0) else { return nil }
        let terminated = path.map { Int8(bitPattern: $0) } + [0]
        return terminated.withUnsafeBufferPointer { bytes in
            bytes.baseAddress.map { URL(fileURLWithFileSystemRepresentation: $0,
                                        isDirectory: false, relativeTo: nil) }
        }
    }
}
