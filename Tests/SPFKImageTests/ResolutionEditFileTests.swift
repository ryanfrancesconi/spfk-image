// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import SPFKBase
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// A file's resolution rewritten in place of its pixels, which stay as they were.
@Suite(.tags(.file))
final class ResolutionEditFileTests: BinTestCase {
    private func rewritten(_ source: URL, resolution: Double = 300) throws -> URL {
        let destination = bin.appending(component: "rewritten-\(source.lastPathComponent)", directoryHint: .notDirectory)
        try ResolutionEdit.rewriteFile(source: source, destination: destination, resolution: resolution)
        return destination
    }

    @Test(arguments: [UTType.jpeg, .heic, .tiff])
    func theResolutionChangesAndThePixelsDoNot(type: UTType) async throws {
        let source = try await ResolutionFixtures.camera(type, in: bin)
        try #require(ResolutionFixtures.resolution(of: source).width == ResolutionFixtures.sourceResolution)

        let destination = try rewritten(source)
        let resolution = ResolutionFixtures.resolution(of: destination)

        #expect(resolution.width == 300)
        #expect(resolution.height == 300)
        #expect(try ResolutionCopyFixtures.pixelsMatch(source, destination))
        #expect(UTType(filenameExtension: destination.pathExtension) == type)
    }

    @Test func aJPEGsScanDataIsNotReencoded() async throws {
        let source = try ResolutionFixtures.cameraJPEG(in: bin)
        let destination = try rewritten(source)

        #expect(try ResolutionCopyFixtures.scanData(of: source) == ResolutionCopyFixtures.scanData(of: destination))
    }

    /// A JPEG stating its density only in JFIF, as `sharksandwich.jpg` does.
    @Test func aJFIFOnlyJPEGTakesTheResolution() throws {
        let source = bin.appending(component: "jfif.jpg", directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: TestBundleResources.shared.sharksandwich, to: source)

        let destination = try rewritten(source)

        #expect(ResolutionFixtures.resolution(of: destination).width == 300)
        #expect(try ResolutionCopyFixtures.pixelsMatch(source, destination))
        #expect(try ResolutionCopyFixtures.scanData(of: source) == ResolutionCopyFixtures.scanData(of: destination))
    }

    @Test(arguments: AdjustmentFileFixtures.GainMapFormat.allCases)
    func aHEICKeepsItsGainMap(format: AdjustmentFileFixtures.GainMapFormat) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let source = try await AdjustmentFileFixtures.gainMapped(.heic, format: format, in: bin)
        try #require(format.info(source) != nil)

        let destination = try rewritten(source)

        #expect(format.info(destination) != nil)
        #expect(ResolutionFixtures.resolution(of: destination).width == 300)
    }

    @Test func aPNGIsRefused() async throws {
        let source = try await ResolutionFixtures.camera(.png, in: bin)
        let destination = bin.appending(component: "rewritten.png", directoryHint: .notDirectory)

        #expect(throws: ImageAdjustmentRenderError.unwritableType(UTType.png.identifier)) {
            try ResolutionEdit.rewriteFile(source: source, destination: destination, resolution: 300)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func anExistingDestinationIsLeftAloneWithTheSource() throws {
        let source = try ResolutionFixtures.cameraJPEG(in: bin)
        let destination = bin.appending(component: "existing.jpg", directoryHint: .notDirectory)
        try Data("existing".utf8).write(to: destination)
        let before = try Data(contentsOf: source)

        #expect(throws: ImageAdjustmentRenderError.destinationExists) {
            try ResolutionEdit.rewriteFile(source: source, destination: destination, resolution: 300)
        }
        #expect(try Data(contentsOf: destination) == Data("existing".utf8))
        #expect(try Data(contentsOf: source) == before)
    }
}
