// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation

/// Puts a picture with transparency on a background chosen from its ink: white behind dark ink,
/// black behind light ink, judged by ``OpaquePixelSummary/brightness`` against ``darkInkBrightness``.
public enum TransparencyFlatten {
    /// Ink brightness under which a picture goes on white.
    public static let darkInkBrightness = 0.5

    public enum Outcome {
        /// No alpha channel, opaque by its summary, or not drawable: `image` itself.
        case asGiven(CGImage)
        /// Nothing is drawn.
        case empty
        /// Each channel is `premultiplied + (1 - alpha) * background`, with no alpha channel.
        case flattened(CGImage, onWhite: Bool)
    }

    /// A picture with no alpha channel is returned without reading a pixel.
    public static func flattened(_ image: CGImage) -> Outcome {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return .asGiven(image)
        default:
            break
        }

        guard let pixels = PremultipliedPixels(image) else { return .asGiven(image) }

        let summary = OpaquePixelSummary(pixels)
        guard !summary.isOpaque, !summary.isEmpty else {
            pixels.deallocate()
            return summary.isEmpty ? .empty : .asGiven(image)
        }

        let onWhite = summary.brightness < darkInkBrightness
        if onWhite { compositeOnWhite(pixels) }

        guard let result = opaqueImage(over: pixels) else { return .asGiven(image) }
        return .flattened(result, onWhite: onWhite)
    }

    /// On black each premultiplied channel is already the composite.
    private static func compositeOnWhite(_ pixels: PremultipliedPixels) {
        let bytes = pixels.bytes.assumingMemoryBound(to: UInt8.self)
        for i in 0 ..< pixels.count {
            let pixel = bytes + i * 4
            let alpha = pixel[3]
            guard alpha < 255 else { continue }
            let rest = 255 - Int(alpha)
            pixel[0] = UInt8(min(255, Int(pixel[0]) + rest))
            pixel[1] = UInt8(min(255, Int(pixel[1]) + rest))
            pixel[2] = UInt8(min(255, Int(pixel[2]) + rest))
        }
    }

    /// A `noneSkipLast` image over `pixels`' bytes, which it frees when released.
    private static func opaqueImage(over pixels: PremultipliedPixels) -> CGImage? {
        guard let provider = CGDataProvider(
            dataInfo: nil, data: pixels.bytes, size: pixels.count * 4,
            releaseData: { _, data, _ in UnsafeMutableRawPointer(mutating: data).deallocate() }
        ) else {
            pixels.deallocate()
            return nil
        }

        return CGImage(
            width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: pixels.bytesPerRow, space: pixels.colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
