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

/// A file already in the chosen type, with nothing about it to change, is copied rather than re-encoded.
@Suite(.tags(.file, .conversion))
final class ImageFormatConverterCopyTests: BinTestCase {
    private func convert(
        _ input: URL,
        to type: UTType,
        quality: Double = 1,
        metadata: ImageMetadataCopyScheme = .copyAll,
        overlayXMP: String? = nil
    ) async throws -> URL {
        let output = bin.appending(component: "out-\(metadata.rawValue)-\(input.lastPathComponent)", directoryHint: .notDirectory)
        let options = ImageConversionOptions(format: type.identifier, quality: quality, metadata: metadata)

        return try await ImageFormatConverter(
            source: ImageConversionSource(input: input, output: output, options: options, overlayXMP: overlayXMP)
        ).convert().output
    }

    private func properties(_ url: URL) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    private func pixelsMatch(_ a: URL, _ b: URL) throws -> Bool {
        let lhs = try #require(CGImageSourceCreateWithURL(a as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let rhs = try #require(CGImageSourceCreateWithURL(b as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        return try ColorProfileFixtures.meanDifference(lhs, rhs, in: CGColorSpace.sRGB) == 0
    }

    private func bytesMatch(_ a: URL, _ b: URL) -> Bool {
        FileManager.default.contentsEqual(atPath: a.path, andPath: b.path)
    }

    // MARK: - Copy All

    @Test(arguments: [UTType.jpeg, .png, .tiff])
    func aFileInTheChosenTypeIsCopied(type: UTType) async throws {
        let input = try await AdjustmentFileFixtures.tagged(type, orientation: 6, in: bin)
        let output = try await convert(input, to: type)

        #expect(output != input)
        #expect(bytesMatch(input, output))
    }

    @Test func aGainMappedHEICIsCopied() async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await AdjustmentFileFixtures.gainMapped(.heic, format: .iso, in: bin)
        let output = try await convert(input, to: .heic)

        #expect(bytesMatch(input, output))
    }

    /// Below full quality a JPEG or HEIC is re-encoded at the quality asked for. A lossless type is copied at any.
    @Test func aLossyTypeIsCopiedOnlyAtFullQuality() async throws {
        let jpeg = try await AdjustmentFileFixtures.tagged(.jpeg, orientation: 1, in: bin)
        let png = try await AdjustmentFileFixtures.tagged(.png, orientation: 1, in: bin)

        #expect(!bytesMatch(jpeg, try await convert(jpeg, to: .jpeg, quality: 0.9)))
        #expect(bytesMatch(png, try await convert(png, to: .png, quality: 0.9)))
    }

    @Test func theInputIsNeverWritten() async throws {
        let input = try await AdjustmentFileFixtures.tagged(.png, orientation: 1, in: bin)
        let before = try Data(contentsOf: input)

        _ = try await convert(input, to: .png, metadata: .copyAllExceptLocation)

        #expect(try Data(contentsOf: input) == before)
    }

    // MARK: - Rewritten metadata

    @Test func exceptLocationRewritesAHEICWithoutItsGPS() async throws {
        let input = try await AdjustmentFileFixtures.tagged(.heic, orientation: 6, in: bin)
        try #require(properties(input)[kCGImagePropertyGPSDictionary as String] != nil)

        let output = try await convert(input, to: .heic, metadata: .copyAllExceptLocation)
        let written = try properties(output)
        let exif = try #require(written[kCGImagePropertyExifDictionary as String] as? [String: Any])

        #expect(written[kCGImagePropertyGPSDictionary as String] == nil)
        #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == AdjustmentFileFixtures.captureDate)
        #expect(written[kCGImagePropertyOrientation as String] as? Int == 6)
        #expect(try pixelsMatch(input, output))
    }

    @Test func anOverlayIsLaidOverAHEICLosslessly() async throws {
        let input = try await AdjustmentFileFixtures.tagged(.heic, orientation: 1, in: bin)
        let overlay = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"><xmp:Rating>4</xmp:Rating>\
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """

        let output = try await convert(input, to: .heic, overlayXMP: overlay)
        let metadata = try #require(CGImageSourceCreateWithURL(output as CFURL, nil).flatMap { CGImageSourceCopyMetadataAtIndex($0, 0, nil) })
        let subject = CGImageMetadataCopyTagWithPath(metadata, nil, "dc:subject" as CFString).flatMap { CGImageMetadataTagCopyValue($0) }

        #expect(CGImageMetadataCopyStringValueWithPath(metadata, nil, "xmp:Rating" as CFString) as String? == "4")
        #expect((subject as? [Any])?.count == AdjustmentFileFixtures.keywords.count)
        #expect(try properties(output)[kCGImagePropertyGPSDictionary as String] != nil)
        #expect(try pixelsMatch(input, output))
    }

    /// The rewrite drops a JPEG's maker notes, so its location is removed by a re-encode.
    @Test func exceptLocationReencodesAJPEG() async throws {
        let input = try await AdjustmentFileFixtures.tagged(.jpeg, orientation: 1, in: bin)
        let output = try await convert(input, to: .jpeg, metadata: .copyAllExceptLocation)

        #expect(try properties(output)[kCGImagePropertyGPSDictionary as String] == nil)
        #expect(try properties(output)[kCGImagePropertyExifDictionary as String] != nil)
    }
}
