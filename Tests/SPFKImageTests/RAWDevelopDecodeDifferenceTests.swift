// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKImage

/// Whether a file's develop differs from its plain decode: only when the decoder's baseline exposure
/// differs from the one the file records.
@Suite(.tags(.file, .rawDevelop), .serialized, .enabled(if: RAWSamples.folder != nil))
struct RAWDevelopDecodeDifferenceTests {
    private func sample(_ name: String) throws -> URL {
        try #require(RAWSamples.url(name), "\(name) is not in the samples folder")
    }

    private func session(_ name: String) async throws -> Bool {
        let url = try sample(name)
        return try await BlockingCallLimiter.shared.run {
            try RAWDevelop.Session(contentsOf: url).developsDifferentlyFromDecode
        }
    }

    /// The iPhone's DNG records the baseline Core Image applies.
    @Test func anIPhoneDNGDevelopsAsItDecodes() async throws {
        #expect(try await !session("01195_LCN Image.DNG"))
    }

    /// Core Image applies 0.05 EV to the DC-S5's DNG, which records 0.
    @Test func aDCS5DNGDevelopsDifferently() async throws {
        #expect(try await session("P1061136.dng"))
    }

    /// The XF10's RAF records no baseline, so nothing corrects it.
    @Test func aRAWRecordingNoBaselineDevelopsAsItDecodes() async throws {
        #expect(try await !session("DSCF0060.RAF"))
    }

    @Test func theConvenienceAnswersWithoutASession() async throws {
        let dng = try sample("P1061136.dng")
        let answer = try await BlockingCallLimiter.shared.run {
            try RAWDevelop.developsDifferentlyFromDecode(contentsOf: dng)
        }
        #expect(answer)
    }

    @Test func aRAWWithNoDecoderAnswersFalse() async throws {
        let nef = try sample("_ZR10268.NEF")
        let answer = try await BlockingCallLimiter.shared.run {
            try RAWDevelop.developsDifferentlyFromDecode(contentsOf: nef)
        }
        #expect(!answer)
    }
}
