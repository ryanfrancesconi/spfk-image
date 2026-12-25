// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import os
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKImage

/// A RAW decode waits for a slot of the limiter it is given, so work with a limiter of its own
/// takes none of ``BlockingCallLimiter/shared``.
@Suite(.tags(.file), .serialized, .enabled(if: RAWSamples.url("DSCF3303.RAF") != nil))
final class StillImageThumbnailLimiterTests {
    @Test func aRAWDecodeWaitsForTheLimiterItIsGiven() async throws {
        let raw = try #require(RAWSamples.url("DSCF3303.RAF"))
        let limiter = BlockingCallLimiter(width: 1)
        let held = LimiterSlotHold(limiter)

        await held.waitUntilHeld()

        let finished = OSAllocatedUnfairLock(initialState: false)
        let decode = Task.detached {
            let image = await StillImageThumbnail.admitted(
                url: raw, maxPixelSize: 512, allowsEmbeddedThumbnail: true, limiter: limiter
            )
            finished.withLock { $0 = true }
            return image
        }

        try await Task.sleep(for: .milliseconds(500))
        #expect(!finished.withLock { $0 })

        held.release()
        #expect(await decode.value != nil)
    }
}

/// Holds a limiter's slot on one thread until released.
final class LimiterSlotHold: Sendable {
    private let isHeld = OSAllocatedUnfairLock(initialState: false)
    private let isReleased = OSAllocatedUnfairLock(initialState: false)

    init(_ limiter: BlockingCallLimiter) {
        Task.detached { [isHeld, isReleased] in
            await limiter.run {
                isHeld.withLock { $0 = true }
                while !isReleased.withLock({ $0 }) { usleep(1000) }
            }
        }
    }

    func waitUntilHeld() async {
        while !isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func release() {
        isReleased.withLock { $0 = true }
    }
}
