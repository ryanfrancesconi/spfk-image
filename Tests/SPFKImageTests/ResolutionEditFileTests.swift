// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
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

    @Test(arguments: [UTType.jpeg, .heic])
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

    /// A PNG keeps its `pHYs` through the copy. A TIFF loses its EXIF capture date and time zone to the copy, and
    /// a Photoshop TIFF its layers and image resources to a rewrap.
    @Test(arguments: [UTType.png, .tiff])
    func aPNGOrTIFFIsRefused(type: UTType) async throws {
        let source = try await ResolutionFixtures.camera(type, in: bin)
        let destination = bin.appendingPathComponent("rewritten").appendingPathExtension(for: type)

        #expect(throws: ImageAdjustmentRenderError.unwritableType(type.identifier)) {
            try ResolutionEdit.rewriteFile(source: source, destination: destination, resolution: 300)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    /// Every field the source states survives but the resolution, in its EXIF, GPS and XMP.
    @Test(arguments: [UTType.jpeg, .heic])
    func nothingButTheResolutionIsLost(type: UTType) async throws {
        let source = try await ResolutionCopyFixtures.tagged(type, in: bin)
        let destination = try rewritten(source)

        let kept = try Self.statedPaths(of: destination)
        let lost = try Self.statedPaths(of: source).subtracting(kept)
        #expect(lost == [], "\(lost.sorted()) // \(kept.sorted())")
        #expect(try ResolutionCopyFixtures.keywordCount(destination) == AdjustmentFileFixtures.keywords.count)
        #expect(try ResolutionCopyFixtures.properties(destination)[kCGImagePropertyOrientation as String] as? Int == 6)
    }

    /// A JPEG's EXIF thumbnail is carried.
    @Test func aJPEGKeepsItsEXIFThumbnail() throws {
        let source = bin.appending(component: "thumbnailed.jpg", directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: TestBundleResources.shared.songbird_exif_thumbnail, to: source)
        try #require(try Self.hasThumbnail(source))

        let destination = try rewritten(source)

        #expect(try Self.hasThumbnail(destination))
    }

    /// Each metadata path `url` holds with its value, the resolution's left out. An array or structure is listed by its
    /// members.
    private static func statedPaths(of url: URL) throws -> Set<String> {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let metadata = try #require(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
        let resolutionPaths: Set<String> = ["tiff:XResolution", "tiff:YResolution", "tiff:ResolutionUnit"]
        var paths = Set<String>()

        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { path, tag in
            let path = path as String

            if !resolutionPaths.contains(path), CGImageMetadataTagGetType(tag) == .string {
                paths.insert("\(path)=\(CGImageMetadataTagCopyValue(tag).map { String(describing: $0) } ?? "")")
            }

            return true
        }

        return paths
    }

    private static func hasThumbnail(_ url: URL) throws -> Bool {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let options = [kCGImageSourceCreateThumbnailFromImageIfAbsent: false, kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options) != nil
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
