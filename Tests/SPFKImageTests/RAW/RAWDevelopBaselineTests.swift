// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import Testing

@testable import SPFKImage

/// The exposure that brings a DNG's develop to the baseline it records.
@Suite
struct RAWDevelopBaselineTests {
    @Test func aDecoderAboveTheRecordedBaselineIsBroughtDown() {
        #expect(RAWDevelop.baselineCorrection(recorded: 0.25, applied: 1.0) == -0.75)
    }

    @Test func aFileRecordingNoBaselineKeepsTheDecoders() {
        #expect(RAWDevelop.baselineCorrection(recorded: nil, applied: 1.0) == 0)
    }

    @Test func aValueThatIsNotANumberCorrectsNothing() {
        #expect(RAWDevelop.baselineCorrection(recorded: .nan, applied: 1.0) == 0)
        #expect(RAWDevelop.baselineCorrection(recorded: 0.25, applied: .infinity) == 0)
    }

    @Test func aFileThatIsNotADNGRecordsNoBaseline() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(RAWDevelop.recordedBaselineExposure(contentsOf: url) == nil)
    }

    @Test func aFileThatIsNotRAWDevelopsAsItDecodes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try !RAWDevelop.developsDifferentlyFromDecode(contentsOf: url))
    }
}
