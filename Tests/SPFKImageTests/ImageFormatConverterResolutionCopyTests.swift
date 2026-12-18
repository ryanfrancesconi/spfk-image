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

/// A resolution written into a file kept in its own type: a lossless copy where it keeps every field, a re-encode
/// where it would not.
@Suite(.tags(.file, .conversion))
final class ImageFormatConverterResolutionCopyTests: BinTestCase {
    private typealias Fixtures = ResolutionCopyFixtures

    // MARK: - The copy write under each scheme

    /// The write the copy route makes, as ``ImageFormatConverter/copy(_:index:to:type:)`` makes it.
    private func copyWrite(_ input: URL, metadata scheme: ImageMetadataCopyScheme) throws -> URL {
        let output = bin.appending(component: "copy-\(scheme.rawValue)-\(input.lastPathComponent)", directoryHint: .notDirectory)
        let source = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
        let type = try #require(CGImageSourceGetType(source))
        let metadata = try #require(ImageFormatConverter.copiedMetadata(source, index: 0, overlay: nil))

        try #require(ResolutionEdit.write(
            source, metadata: metadata, resolution: 300, excludesGPS: scheme == .copyAllExceptLocation, to: output, type: type
        ))

        return output
    }

    @Test(arguments: [UTType.jpeg, .heic])
    func copyAllKeepsEveryField(type: UTType) async throws {
        let input = try await Fixtures.tagged(type, in: bin)
        let output = try copyWrite(input, metadata: .copyAll)
        let exif = try Fixtures.exif(output)

        #expect(ResolutionFixtures.resolution(of: output).width == 300)
        #expect(try Fixtures.statesLocation(output))
        #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == AdjustmentFileFixtures.captureDate)
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == ResolutionFixtures.timeZoneOffset)
        #expect(try Fixtures.keywordCount(output) == AdjustmentFileFixtures.keywords.count)
        #expect(try Fixtures.properties(output)[kCGImagePropertyOrientation as String] as? Int == 6)
        #expect(try Fixtures.pixelsMatch(input, output))
    }

    @Test(arguments: [UTType.jpeg, .heic])
    func exceptLocationRemovesEveryLocationField(type: UTType) async throws {
        let input = try await Fixtures.tagged(type, in: bin)
        try #require(try Fixtures.statesLocation(input))

        let output = try copyWrite(input, metadata: .copyAllExceptLocation)

        #expect(try !Fixtures.statesLocation(output))
        #expect(try Fixtures.exif(output)[kCGImagePropertyExifDateTimeOriginal as String] as? String == AdjustmentFileFixtures.captureDate)
        #expect(try Fixtures.keywordCount(output) == AdjustmentFileFixtures.keywords.count)
        #expect(ResolutionFixtures.resolution(of: output).width == 300)
    }

    @Test func aGainMappedHEICKeepsItsMapUnderEitherScheme() async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await Fixtures.taggedGainMappedHEIC(in: bin)
        try #require(AdjustmentFileFixtures.GainMapFormat.iso.info(input) != nil)
        try #require(try Fixtures.statesLocation(input))

        for scheme in [ImageMetadataCopyScheme.copyAll, .copyAllExceptLocation] {
            let output = try copyWrite(input, metadata: scheme)

            #expect(AdjustmentFileFixtures.GainMapFormat.iso.info(output) != nil, "\(scheme)")
            #expect(try Fixtures.statesLocation(output) == (scheme == .copyAll), "\(scheme)")
        }
    }

    /// Why TIFF takes the rewrap: the copy loses its time zone, and keeps part of its location under Except Location.
    @Test func aTIFFLosesFieldsInTheCopy() async throws {
        let input = try await Fixtures.tagged(.tiff, in: bin)
        try #require(try Fixtures.exif(input)[kCGImagePropertyExifOffsetTimeOriginal as String] != nil)

        #expect(try Fixtures.exif(copyWrite(input, metadata: .copyAll))[kCGImagePropertyExifOffsetTimeOriginal as String] == nil)
        #expect(try Fixtures.statesLocation(copyWrite(input, metadata: .copyAllExceptLocation)))
    }

    // MARK: - Original Format with a resolution

    private func convert(
        _ input: URL,
        quality: Double = 0.5,
        sizeLimit: ImageSizeLimit? = nil,
        metadata: ImageMetadataCopyScheme = .copyAll,
        overlayXMP: String? = nil
    ) async throws -> URL {
        let output = bin.appending(component: "own-\(metadata.rawValue)-\(quality)-\(input.lastPathComponent)", directoryHint: .notDirectory)

        // The format is a placeholder the input's own type replaces.
        let options = ImageConversionOptions(
            format: UTType.png.identifier, quality: quality, sizeLimit: sizeLimit, resolution: 300, metadata: metadata, keepsInputType: true
        )

        return try await ImageFormatConverter(
            source: ImageConversionSource(input: input, output: output, options: options, overlayXMP: overlayXMP)
        ).convert().output
    }

    @Test(arguments: [UTType.jpeg, .heic], [0.5, 1])
    func aJPEGOrHEICIsCopiedAtAnyQuality(type: UTType, quality: Double) async throws {
        let input = try await ResolutionFixtures.camera(type, in: bin)
        let output = try await convert(input, quality: quality)

        #expect(ResolutionFixtures.resolution(of: output).width == 300)
        #expect(try Fixtures.pixelsMatch(input, output))
        #expect(try Fixtures.exif(output)[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == ResolutionFixtures.timeZoneOffset)

        if type == .jpeg {
            #expect(try Fixtures.scanData(of: input) == Fixtures.scanData(of: output))
        }
    }

    @Test func exceptLocationCopiesAJPEGWithoutItsLocation() async throws {
        let input = try await Fixtures.tagged(.jpeg, in: bin)
        let output = try await convert(input, metadata: .copyAllExceptLocation)

        #expect(try !Fixtures.statesLocation(output))
        #expect(ResolutionFixtures.resolution(of: output).width == 300)
        #expect(try Fixtures.scanData(of: input) == Fixtures.scanData(of: output))
    }

    @Test func anOverlayIsLaidOverTheCopy() async throws {
        let input = try await Fixtures.tagged(.jpeg, in: bin)
        let overlay = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"><xmp:Rating>4</xmp:Rating>\
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """

        let output = try await convert(input, overlayXMP: overlay)
        let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        let metadata = try #require(CGImageSourceCopyMetadataAtIndex(source, 0, nil))

        #expect(CGImageMetadataCopyStringValueWithPath(metadata, nil, "xmp:Rating" as CFString) as String? == "4")
        #expect(try Fixtures.keywordCount(output) == AdjustmentFileFixtures.keywords.count)
        #expect(try Fixtures.scanData(of: input) == Fixtures.scanData(of: output))
    }

    /// Strip All cannot be written by the copy, so it re-encodes.
    @Test func stripAllReencodes() async throws {
        let input = try await Fixtures.tagged(.jpeg, in: bin)
        let output = try await convert(input, metadata: .stripAll)

        #expect(try !Fixtures.statesLocation(output))
        #expect(try Fixtures.exif(output)[kCGImagePropertyExifDateTimeOriginal as String] == nil)
        #expect(ResolutionFixtures.resolution(of: output).width == 300)
        #expect(try Fixtures.scanData(of: input) != Fixtures.scanData(of: output))
    }

    /// TIFF rewraps, which keeps its pixels and every field.
    @Test func aTIFFIsRewrapped() async throws {
        let input = try await ResolutionFixtures.camera(.tiff, in: bin)
        let output = try await convert(input)

        #expect(UTType(filenameExtension: output.pathExtension) == .tiff)
        #expect(ResolutionFixtures.resolution(of: output).width == 300)
        #expect(try Fixtures.pixelsMatch(input, output))
        #expect(try Fixtures.exif(output)[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == ResolutionFixtures.timeZoneOffset)
    }

    @Test func aPNGIsReencoded() async throws {
        let input = try await ResolutionFixtures.camera(.png, in: bin)
        let output = try await convert(input)

        #expect(UTType(filenameExtension: output.pathExtension) == .png)
        #expect(ResolutionFixtures.resolution(of: output).width == 300)
    }

    @Test(arguments: [UTType.jpeg, .heic, .tiff])
    func aSizeReencodes(type: UTType) async throws {
        let input = try await ResolutionFixtures.camera(type, in: bin)
        let output = try await convert(input, sizeLimit: .longEdge(pixels: 100))
        let properties = try Fixtures.properties(output)

        #expect(max(properties[kCGImagePropertyPixelWidth as String] as? Int ?? 0, properties[kCGImagePropertyPixelHeight as String] as? Int ?? 0) == 100)
        #expect(ResolutionFixtures.resolution(of: output).width == 300)
        #expect(try Fixtures.contentType(of: output) == type.identifier)
    }
}
