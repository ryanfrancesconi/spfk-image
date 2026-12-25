// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import os
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKImage

/// RAW reads that run unadmitted: the embedded-preview size of a RAW with no decoder, and the
/// `CIRAWFilter` open behind `RAWDevelop.hasDecoder(contentsOf:)`. If either waited on Dispatch work
/// that needs a thread of its own, more concurrent calls than there are cooperative threads would
/// never finish. Each case starts that many and requires every one to occupy a pool thread at once.
@Suite(.tags(.file, .rawDevelop, .exclusive), .serialized, .enabled(if: RAWSamples.folder != nil))
struct RAWUnadmittedReadConcurrencyTests {
    /// `_ZR10268.NEF` is a Nikon ZR High Efficiency* file this Mac cannot develop; `DSCF4449.RAF` develops.
    private static let undecodable = "_ZR10268.NEF"
    private static let decodable = "DSCF4449.RAF"

    private static var callCount: Int { ProcessInfo.processInfo.activeProcessorCount + 2 }

    private func sample(_ name: String) throws -> URL {
        try #require(RAWSamples.url(name), "\(name) is not in the samples folder")
    }

    /// Runs `body` from `callCount` task-group children at once, `repeats` times each, and returns how many
    /// returned true and the most that were inside `body` together.
    private func callConcurrently(
        _ what: String,
        repeats: Int = 3,
        body: @escaping @Sendable () -> Bool
    ) async -> (succeeded: Int, peak: Int) {
        let count = Self.callCount
        let watchdog = ReadWatchdog(seconds: 240, message: "\(count) concurrent \(what) calls never finished")
        defer { watchdog.cancel() }

        let inFlight = OSAllocatedUnfairLock(initialState: (current: 0, peak: 0))

        let succeeded = await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< count {
                group.addTask {
                    var result = true

                    for _ in 0 ..< repeats {
                        inFlight.withLock {
                            $0.current += 1
                            $0.peak = max($0.peak, $0.current)
                        }
                        defer { inFlight.withLock { $0.current -= 1 } }

                        result = body() && result
                    }

                    return result
                }
            }

            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }

        return (succeeded, inFlight.withLock { $0.peak })
    }

    private func expectAllFinished(_ result: (succeeded: Int, peak: Int)) {
        #expect(result.succeeded == Self.callCount)
        #expect(result.peak >= ProcessInfo.processInfo.activeProcessorCount)
    }

    /// The preview decode a RAW without pixel keys is sized by.
    @Test func moreNoDecoderPreviewSizesThanCoresAllFinish() async throws {
        let url = try sample(Self.undecodable)

        await expectAllFinished(callConcurrently("rawPreviewSize") {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
            return StillImageThumbnail.rawPreviewSize(of: source) != nil
        })
    }

    @Test func moreDecoderChecksOnADecodableRAWThanCoresAllFinish() async throws {
        let url = try sample(Self.decodable)

        await expectAllFinished(callConcurrently("hasDecoder \(Self.decodable)") {
            RAWDevelop.hasDecoder(contentsOf: url)
        })
    }

    @Test func moreDecoderChecksOnAnUndecodableRAWThanCoresAllFinish() async throws {
        let url = try sample(Self.undecodable)

        await expectAllFinished(callConcurrently("hasDecoder \(Self.undecodable)") {
            !RAWDevelop.hasDecoder(contentsOf: url)
        })
    }
}

/// Stops the process when not cancelled in time. A plain `Thread`, because a deadlocked cooperative pool
/// cannot run the task a Swift Testing time limit would need.
private final class ReadWatchdog: Sendable {
    private let isCancelled = OSAllocatedUnfairLock(initialState: false)

    init(seconds: TimeInterval, message: String) {
        let isCancelled = isCancelled

        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: seconds)
            guard !isCancelled.withLock({ $0 }) else { return }
            fatalError("Deadlock: \(message)")
        }
    }

    func cancel() {
        isCancelled.withLock { $0 = true }
    }
}
