// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation

/// What a picture's non-transparent pixels add up to, from one read of them.
///
/// A pixel counts as ink when its alpha is above ``inkAlphaThreshold``.
public struct OpaquePixelSummary: Sendable, Equatable {
    /// Alpha, of 255, a pixel must exceed to count as ink.
    public static let inkAlphaThreshold: UInt8 = 5
    /// Coverage above which a picture is treated as opaque.
    public static let opaqueCoverage = 0.99
    /// Rec. 601 luminance weights of red, green and blue, in thousandths.
    static let luminanceWeights: (red: Int, green: Int, blue: Int) = (299, 587, 114)

    /// The ink's summed alpha over the pixel count, 0...1.
    public let coverage: Double
    /// The ink's mean luminance weighted by alpha, 0...1; 0 when ``isEmpty``.
    public let brightness: Double

    public var isOpaque: Bool { coverage > Self.opaqueCoverage }
    public var isEmpty: Bool { coverage == 0 }

    /// Reads `image` once; nil when it cannot be drawn.
    public init?(_ image: CGImage) {
        guard let pixels = PremultipliedPixels(image) else { return nil }
        defer { pixels.deallocate() }
        self.init(pixels)
    }

    init(_ pixels: PremultipliedPixels) {
        let bytes = pixels.bytes.assumingMemoryBound(to: UInt8.self)
        let weights = Self.luminanceWeights
        var alphaSum = 0, luminanceSum = 0

        for i in 0 ..< pixels.count {
            let pixel = bytes + i * 4
            let alpha = pixel[3]
            guard alpha > Self.inkAlphaThreshold else { continue }
            alphaSum += Int(alpha)
            luminanceSum += weights.red * Int(pixel[0]) + weights.green * Int(pixel[1]) + weights.blue * Int(pixel[2])
        }

        coverage = Double(alphaSum) / 255 / Double(pixels.count)
        brightness = alphaSum > 0 ? Double(luminanceSum) / 1000 / Double(alphaSum) : 0
    }
}
