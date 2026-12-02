// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import simd

extension DominantColor {
    /// Palette clusters of one hue and lightness, judged as one.
    struct Pool {
        /// The most colorful member.
        var representative: Center
        var share: Double
    }

    /// The most interesting pool large enough for its color, near-black only when parameters allow;
    /// the largest pool when none is.
    static func choose(from clusters: [Center], parameters: Parameters) -> Pool? {
        func color(_ cluster: Center) -> Double {
            cluster.center.x < parameters.nearBlackLightness ? 0 : max(0, chroma(cluster.center) - parameters.grayChroma)
        }

        let pools = pooled(clusters, parameters: parameters, color: color)
        let candidates = pools.filter { pool in
            pool.share >= requiredShare(color: color(pool.representative), parameters: parameters)
                && (parameters.choosesNearBlack || pool.representative.center.x >= parameters.nearBlackLightness)
        }

        func interest(_ pool: Pool) -> Double {
            let color = color(pool.representative) + parameters.colorlessInterest
            let lightness = pow(max(0, pool.representative.center.x), parameters.lightnessWeight)
            return color * color * lightness * pool.share.squareRoot()
        }

        // Pools are largest first, so a tie goes to the larger pool.
        var best: Pool?
        for pool in candidates where best.map({ interest(pool) > interest($0) }) ?? true {
            best = pool
        }
        return best ?? pools.max { $0.share < $1.share }
    }

    /// `clusters`, largest first, each colored one joined to the first colored pool within
    /// ``poolHue`` and ``poolLightness`` of that pool's first member.
    static func pooled(_ clusters: [Center], parameters: Parameters, color: (Center) -> Double) -> [Pool] {
        var pools = [(first: Center, pool: Pool)]()

        for cluster in clusters {
            let index = color(cluster) > 0 ? pools.firstIndex { entry in
                color(entry.first) > 0
                    && hueDifference(entry.first.center, cluster.center) <= parameters.poolHue
                    && abs(entry.first.center.x - cluster.center.x) <= parameters.poolLightness
            } : nil

            guard let index else {
                pools.append((cluster, Pool(representative: cluster, share: cluster.share)))
                continue
            }

            pools[index].pool.share += cluster.share
            if color(cluster) > color(pools[index].pool.representative) {
                pools[index].pool.representative = cluster
            }
        }

        return pools.map(\.pool)
    }

    /// The share a pool needs to be chosen, for its chroma beyond ``grayChroma``: ``minimumShare`` when
    /// colorless, falling linearly to ``vividShare`` at ``vividChroma`` and above.
    static func requiredShare(color: Double, parameters: Parameters) -> Double {
        let vividness = min(1, color / parameters.vividChroma)
        return parameters.minimumShare - (parameters.minimumShare - parameters.vividShare) * vividness
    }

    /// The difference between the Oklch hues of `a` and `b`, in degrees, 0...180.
    static func hueDifference(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let difference = abs(ColorMath.oklchHue(a) - ColorMath.oklchHue(b))
        return min(difference, 360 - difference)
    }
}
