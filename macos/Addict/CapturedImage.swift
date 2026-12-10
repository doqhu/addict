import AddictBridge
import CoreGraphics
import os

nonisolated final class CapturedImage: ForeignImage {
    private static let nextIdentity = OSAllocatedUnfairLock(initialState: UInt64(0))
    private let token: UInt64
    let pixels: CGImage
    let scale: CGFloat

    init(pixels: CGImage, scale: CGFloat) {
        self.pixels = pixels
        self.scale = scale
        token = Self.nextIdentity.withLock {
            $0 += 1
            return $0
        }
    }

    func identity() -> UInt64 { token }
}
