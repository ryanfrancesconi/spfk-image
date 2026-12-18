// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import Testing

@testable import SPFKImage

/// Rewriting a selection's resolution holds no more memory at the end than after its first files.
@Suite(.tags(.file, .slow, .exclusive), .serialized)
final class ResolutionEditMemoryTests: BinTestCase {
    @Test func rewritingPhotoSizedJPEGsHoldsNoMemoryPerFile() async throws {
        let input = try AdjustmentFileFixtures.sizedJPEG(width: 4032, height: 3024, in: bin)
        let bin = bin

        let grown = try await retainedMemoryMB(warmUp: 16, measured: 60, width: 8) { index in
            let output = bin.appendingPathComponent("rewritten-\(index).jpg")
            try ResolutionEdit.rewriteFile(source: input, destination: output, resolution: 300)
            try FileManager.default.removeItem(at: output)
        }

        #expect(grown < 100, "grew \(Int(grown)) MB over 60 files")
    }
}
