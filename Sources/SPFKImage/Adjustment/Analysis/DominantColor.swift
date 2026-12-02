// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation
import SPFKBase
import simd

/// The color that stands out in a picture: a palette from k-means over its opaque pixels in Oklab,
/// then a choice among it.
///
/// Palette clusters of near-identical hue and lightness are pooled, sharing their area and represented
/// by their most colorful member. A pool's interest is `(color + colorlessInterest)² × lightness² ×
/// √share`, where color is chroma beyond ``grayChroma``; a pool smaller than its color allows is passed
/// over, and the most interesting wins. The same picture always gives the same result.
public struct DominantColor: Sendable, Equatable {
    public struct Cluster: Sendable, Equatable {
        public let color: HexColor
        /// Of the picture's opaque pixels, 0...1.
        public let share: Double
    }

    /// The chosen color, opaque.
    public let color: HexColor
    /// The share of the opaque pixels the chosen color's pool covers.
    public let share: Double
    /// The picture's palette, largest share first. Spot clusters' shares overlap the others'.
    public let clusters: [Cluster]

    /// The long edge, in pixels, a picture is analyzed at.
    public static let analysisSize = 64
    /// Clusters k-means looks for; fewer when the picture has fewer distinct colors.
    public static let clusterCount = 12
    /// Oklab lightness below which a cluster is near-black, where chroma means little, so it counts as
    /// gray.
    public static let nearBlackLightness = 0.2
    /// The share of near-black pixels at which a picture counts as blank: a fade, a black leader.
    public static let blankShare = 0.95
    /// The share a colorless cluster needs to be chosen; the need falls linearly with chroma beyond
    /// ``grayChroma`` to ``vividShare`` at ``vividChroma`` and above.
    public static let minimumShare = 0.05
    public static let vividShare = 0.003
    public static let vividChroma = 0.15
    /// Chroma that still reads as gray: a snowfield's bluish shadow, a gray-green forest. Interest and
    /// the share floor count only chroma beyond it.
    public static let grayChroma = 0.03
    /// The interest a colorless pool keeps, added to its color, so among grays lightness and area decide.
    public static let colorlessInterest = 0.04
    /// Palette clusters pool when both have color and they differ by at most this hue, in degrees,
    /// and ``poolLightness`` in Oklab lightness.
    public static let poolHue = 25.0
    public static let poolLightness = 0.2
    /// The power of lightness in a pool's interest: a lighter pool stands out more.
    public static let lightnessWeight = 2.0
    /// Whether a near-black pool can be chosen while another pool is large enough to be.
    public static let choosesNearBlack = true
    /// Whether near-black pixels are set aside as one cluster before k-means, so its clusters are
    /// spent on the rest of the picture.
    public static let separatesNearBlack = true
    /// Extra clusters found among only the colorful pixels (chroma at least ``spotChroma``), so a small
    /// colored spot gets a center of its own; 0 for none. Their shares overlap the area clusters'.
    public static let spotClusterCount = 3
    public static let spotChroma = 0.08

    /// The constants above, together, so an evaluation can vary them.
    public struct Parameters: Sendable, Equatable {
        public var analysisSize: Int
        public var clusterCount: Int
        public var nearBlackLightness: Double
        public var blankShare: Double
        public var minimumShare: Double
        public var vividShare: Double
        public var vividChroma: Double
        public var grayChroma: Double
        public var colorlessInterest: Double
        public var poolHue: Double
        public var poolLightness: Double
        public var lightnessWeight: Double
        public var separatesNearBlack: Bool
        public var spotClusterCount: Int
        public var choosesNearBlack = DominantColor.choosesNearBlack

        public static let `default` = Parameters(
            analysisSize: DominantColor.analysisSize,
            clusterCount: DominantColor.clusterCount,
            nearBlackLightness: DominantColor.nearBlackLightness,
            blankShare: DominantColor.blankShare,
            minimumShare: DominantColor.minimumShare,
            vividShare: DominantColor.vividShare,
            vividChroma: DominantColor.vividChroma,
            grayChroma: DominantColor.grayChroma,
            colorlessInterest: DominantColor.colorlessInterest,
            poolHue: DominantColor.poolHue,
            poolLightness: DominantColor.poolLightness,
            lightnessWeight: DominantColor.lightnessWeight,
            separatesNearBlack: DominantColor.separatesNearBlack,
            spotClusterCount: DominantColor.spotClusterCount
        )

        /// For a video's frames, where letterbox bars and dark openings make near-black large and the
        /// setting matters more than a small subject: near-black is never chosen while anything else
        /// can be, a neutral needs less area, and a colorless pool keeps more interest.
        public static let video: Parameters = {
            var parameters = Parameters.default
            parameters.minimumShare = 0.02
            parameters.colorlessInterest = 0.08
            parameters.choosesNearBlack = false
            return parameters
        }()

        public init(
            analysisSize: Int,
            clusterCount: Int,
            nearBlackLightness: Double,
            blankShare: Double,
            minimumShare: Double,
            vividShare: Double,
            vividChroma: Double,
            grayChroma: Double,
            colorlessInterest: Double,
            poolHue: Double,
            poolLightness: Double,
            lightnessWeight: Double,
            separatesNearBlack: Bool,
            spotClusterCount: Int
        ) {
            self.analysisSize = analysisSize
            self.clusterCount = clusterCount
            self.nearBlackLightness = nearBlackLightness
            self.blankShare = blankShare
            self.minimumShare = minimumShare
            self.vividShare = vividShare
            self.vividChroma = vividChroma
            self.grayChroma = grayChroma
            self.colorlessInterest = colorlessInterest
            self.poolHue = poolHue
            self.poolLightness = poolLightness
            self.lightnessWeight = lightnessWeight
            self.separatesNearBlack = separatesNearBlack
            self.spotClusterCount = spotClusterCount
        }
    }

    /// `image` analyzed; nil when it has no opaque pixel or cannot be drawn.
    public init?(_ image: CGImage, parameters: Parameters = .default) {
        self.init([image], parameters: parameters)
    }

    /// `images` analyzed as one picture: their pixels pooled, so a color's share is of every image
    /// together. Nil when no image has an opaque pixel; an image that cannot be drawn adds none.
    public init?(_ images: [CGImage], parameters: Parameters = .default) {
        let pixels = images.flatMap { Self.oklabPixels(of: $0, analysisSize: parameters.analysisSize) ?? [] }
        guard !pixels.isEmpty else { return nil }

        let area = parameters.separatesNearBlack
            ? Self.clusters(of: pixels, count: parameters.clusterCount, nearBlackBelow: parameters.nearBlackLightness)
            : Self.clusters(of: pixels, count: parameters.clusterCount)
        let clusters = Self.adding(spots: parameters.spotClusterCount, of: pixels, to: area, parameters: parameters)
        guard let chosen = Self.choose(from: clusters, parameters: parameters) else { return nil }

        color = Self.hexColor(oklab: chosen.representative.center)
        share = chosen.share
        self.clusters = clusters.map { Cluster(color: Self.hexColor(oklab: $0.center), share: $0.share) }
    }

    /// Whether at least ``Parameters/blankShare`` of `image`'s opaque pixels are near-black. An image
    /// with no opaque pixel, or that cannot be drawn, is blank.
    public static func isBlank(_ image: CGImage, parameters: Parameters = .default) -> Bool {
        guard let pixels = oklabPixels(of: image, analysisSize: parameters.analysisSize), !pixels.isEmpty else { return true }

        let dark = pixels.count { $0.x < parameters.nearBlackLightness }
        return Double(dark) / Double(pixels.count) >= parameters.blankShare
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
    /// the long edge at most `analysisSize`, un-premultiplied, in Oklab. Nil when it cannot be drawn.
    static func oklabPixels(of image: CGImage, analysisSize: Int) -> [SIMD3<Double>]? {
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
