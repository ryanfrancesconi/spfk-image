// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import SPFKVisualBase
import Testing

@testable import SPFKImage

/// Save over many cropped or resized files holds no more memory at the end than after its first files.
@Suite(.serialized, .tags(.file, .slow, .exclusive))
final class ImageAdjustmentFileRenderMemoryTests: BinTestCase {
    @Test(arguments: [ImageFormatConverterMemoryTests.photoCrop, ImageFormatConverterMemoryTests.photoCorrectedCrop])
    func croppedSavesHoldNoMemoryPerFile(crop: CropEdit) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await ImageFormatConverterMemoryTests.photoSizedGainMappedHEIC(in: bin)
        try #require(AdjustmentFileFixtures.GainMapFormat.iso.info(input) != nil)

        let renderer = ImageAdjustmentRenderer()
        let bin = bin

        let grown = try await retainedMemoryMB(warmUp: 16, measured: 60, width: 8) { index in
            let output = bin.appendingPathComponent("saved-\(index).heic")
            try await renderer.renderFile(
                ImageAdjustmentDescription(), crop: crop, source: input, destination: output
            )
            try FileManager.default.removeItem(at: output)
        }

        #expect(grown < 100, "grew \(Int(grown)) MB over 60 files")
    }

    @Test func resizedSavesHoldNoMemoryPerFile() async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await ImageFormatConverterMemoryTests.photoSizedGainMappedHEIC(in: bin)
        try #require(AdjustmentFileFixtures.GainMapFormat.iso.info(input) != nil)

        let renderer = ImageAdjustmentRenderer()
        let bin = bin

        let grown = try await retainedMemoryMB(warmUp: 16, measured: 60, width: 8) { index in
            let output = bin.appendingPathComponent("resized-\(index).heic")
            try await renderer.renderFile(
                ImageAdjustmentDescription(), sizeLimit: .longEdge(pixels: 2048), resolution: 300, source: input, destination: output
            )
            try FileManager.default.removeItem(at: output)
        }

        #expect(grown < 100, "grew \(Int(grown)) MB over 60 files")
    }
}
