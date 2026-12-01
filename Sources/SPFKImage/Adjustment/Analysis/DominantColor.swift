// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation
import SPFKBase
import simd

/// The color a picture is predominantly, from k-means over its opaque pixels in Oklab.
///
/// A chromatic color is preferred: a neutral cluster wins only when the chromatic clusters together
/// hold less than ``minimumChromaticShare`` of the picture. The same picture always gives the same
/// result.
public struct DominantColor: Sendable, Equatable {
    public struct Cluster: Sendable, Equatable {
        public let color: HexColor
        /// Of the picture's opaque pixels, 0...1.
        public let share: Double
    }

    /// The chosen color, opaque.
    public let color: HexColor
    /// The chosen cluster's share of the opaque pixels.
    public let share: Double
    /// Every cluster, largest share first.
    public let clusters: [Cluster]

    /// The long edge, in pixels, a picture is analyzed at.
    public static let analysisSize = 64
    /// Clusters k-means looks for; fewer when the picture has fewer distinct colors.
    public static let clusterCount = 6
    /// Oklab chroma below which a cluster counts as neutral.
    public static let neutralChroma = 0.04
    /// The chromatic clusters' total share below which the largest cluster wins whatever its chroma.
    public static let minimumChromaticShare = 0.15

    /// `image` analyzed; nil when it has no opaque pixel or cannot be drawn.
    public init?(_ image: CGImage) {
        guard let pixels = Self.oklabPixels(of: image), !pixels.isEmpty else { return nil }

        let clusters = Self.clusters(of: pixels, count: Self.clusterCount)
        guard let largest = clusters.first else { return nil }

        let chromatic = clusters.filter { Self.chroma($0.center) >= Self.neutralChroma }
        let chromaticShare = chromatic.reduce(0) { $0 + $1.share }
        let chosen = chromaticShare >= Self.minimumChromaticShare ? chromatic.first ?? largest : largest

        color = Self.hexColor(oklab: chosen.center)
        share = chosen.share
        self.clusters = clusters.map { Cluster(color: Self.hexColor(oklab: $0.center), share: $0.share) }
    }

    static func chroma(_ oklab: SIMD3<Double>) -> Double {
        simd_length(SIMD2(oklab.y, oklab.z))
    }

    // MARK: - Matching

    /// The Euclidean distance between `a` and `b` in Oklab, ignoring alpha.
    public static func oklabDistance(_ a: HexColor, _ b: HexColor) -> Double {
        simd_distance(oklab(a), oklab(b))
    }

    /// The candidate nearest `color` in Oklab, or nil when none is within `threshold`. A tie goes to
    /// the earlier candidate.
    public static func nearest(
        to color: HexColor,
        in candidates: [HexColor],
        within threshold: Double
    ) -> (color: HexColor, distance: Double)? {
        let target = oklab(color)
        var best: (color: HexColor, distance: Double)?

        for candidate in candidates {
            let distance = simd_distance(target, oklab(candidate))
            if distance < best?.distance ?? .infinity { best = (candidate, distance) }
        }

        guard let best, best.distance <= threshold else { return nil }
        return best
    }

    static func oklab(_ color: HexColor) -> SIMD3<Double> {
        ColorMath.oklab(SIMD3(Double(color.red), Double(color.green), Double(color.blue)))
    }

    static func hexColor(oklab: SIMD3<Double>) -> HexColor {
        let linear = simd_clamp(ColorMath.linearSRGB(oklab: oklab), SIMD3(repeating: 0), SIMD3(repeating: 1))
        return HexColor(
            red: ColorMath.sRGBEncoded(linear.x),
            green: ColorMath.sRGBEncoded(linear.y),
            blue: ColorMath.sRGBEncoded(linear.z)
        )
    }

    // MARK: - Pixels

    /// `image`'s pixels with alpha above ``OpaquePixelSummary/inkAlphaThreshold``, drawn into sRGB with
    /// the long edge at most ``analysisSize``, un-premultiplied, in Oklab. Nil when it cannot be drawn.
    static func oklabPixels(of image: CGImage) -> [SIMD3<Double>]? {
        let longEdge = max(image.width, image.height)
        guard longEdge > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let scale = min(1, Double(analysisSize) / Double(longEdge))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))

        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ), let data = context.data else { return nil }

        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var pixels = [SIMD3<Double>]()
        pixels.reserveCapacity(width * height)

        for row in 0 ..< height {
            let rowStart = bytes + row * context.bytesPerRow
            for column in 0 ..< width {
                let pixel = rowStart + column * 4
                let alpha = pixel[3]
                guard alpha > OpaquePixelSummary.inkAlphaThreshold else { continue }

                let premultiplied = SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
                let encoded = simd_clamp(premultiplied / Double(alpha), SIMD3(repeating: 0), SIMD3(repeating: 1))
                pixels.append(ColorMath.oklab(encoded))
            }
        }

        return pixels
    }
}
