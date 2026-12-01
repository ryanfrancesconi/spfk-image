// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import simd

extension DominantColor {
    struct Center {
        var center: SIMD3<Double>
        var share: Double
    }

    static let maximumIterations = 20
    static let convergence = 1e-4

    /// Bins per axis of the coarse Oklab histogram the centers start from.
    static let seedBins = 8
    /// The a and b range the histogram covers; sRGB stays within it.
    static let seedChromaRange = 0.4

    /// k-means of `pixels` into at most `count` clusters, largest share first.
    static func clusters(of pixels: [SIMD3<Double>], count: Int) -> [Center] {
        var centers = seeds(of: pixels, count: count)
        guard !centers.isEmpty else { return [] }

        var assignment = [Int](repeating: 0, count: pixels.count)
        var sizes = [Int](repeating: 0, count: centers.count)

        for _ in 0 ..< maximumIterations {
            var sums = [SIMD3<Double>](repeating: .zero, count: centers.count)
            sizes = [Int](repeating: 0, count: centers.count)

            for (index, pixel) in pixels.enumerated() {
                let nearest = nearestCenter(to: pixel, in: centers)
                assignment[index] = nearest
                sums[nearest] += pixel
                sizes[nearest] += 1
            }

            var movement = 0.0
            for index in centers.indices where sizes[index] > 0 {
                let moved = sums[index] / Double(sizes[index])
                movement = max(movement, simd_distance(moved, centers[index]))
                centers[index] = moved
            }

            if movement < convergence { break }
        }

        let total = Double(pixels.count)
        return centers.indices
            .filter { sizes[$0] > 0 }
            .sorted { sizes[$0] != sizes[$1] ? sizes[$0] > sizes[$1] : $0 < $1 }
            .map { Center(center: centers[$0], share: Double(sizes[$0]) / total) }
    }

    private static func nearestCenter(to pixel: SIMD3<Double>, in centers: [SIMD3<Double>]) -> Int {
        var nearest = 0
        var nearestDistance = Double.infinity

        for (index, center) in centers.enumerated() {
            let distance = simd_distance_squared(pixel, center)
            if distance < nearestDistance {
                nearest = index
                nearestDistance = distance
            }
        }

        return nearest
    }

    /// Starting centers: the mean of the most populated histogram bin, then repeatedly the bin whose
    /// population times its squared distance from the nearest chosen center is largest. No randomness,
    /// so a picture always clusters the same way.
    static func seeds(of pixels: [SIMD3<Double>], count: Int) -> [SIMD3<Double>] {
        let bins = seedBins
        var sums = [SIMD3<Double>](repeating: .zero, count: bins * bins * bins)
        var populations = [Int](repeating: 0, count: bins * bins * bins)

        func slot(_ value: Double, low: Double, high: Double) -> Int {
            min(bins - 1, max(0, Int((value - low) / (high - low) * Double(bins))))
        }

        for pixel in pixels {
            let bin = (slot(pixel.x, low: 0, high: 1) * bins + slot(pixel.y, low: -seedChromaRange, high: seedChromaRange)) * bins
                + slot(pixel.z, low: -seedChromaRange, high: seedChromaRange)
            sums[bin] += pixel
            populations[bin] += 1
        }

        let occupied = populations.indices.filter { populations[$0] > 0 }
        let means = occupied.map { sums[$0] / Double(populations[$0]) }
        var chosen = [SIMD3<Double>]()
        var nearestDistance = [Double](repeating: .infinity, count: occupied.count)

        while chosen.count < count {
            var best: (index: Int, score: Double)?

            for index in occupied.indices {
                let score = Double(populations[occupied[index]]) * (chosen.isEmpty ? 1 : nearestDistance[index])
                if score > best?.score ?? 0 { best = (index, score) }
            }

            guard let best else { break }
            let seed = means[best.index]
            chosen.append(seed)

            for index in occupied.indices {
                nearestDistance[index] = min(nearestDistance[index], simd_distance_squared(means[index], seed))
            }
        }

        return chosen
    }
}
