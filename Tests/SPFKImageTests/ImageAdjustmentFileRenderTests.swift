// Copyright Ryan Francesconi. All Rights Reserved.

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// Save's render: adjusted pixels written in the source's format, keeping its metadata, orientation and
/// auxiliary images, and nothing left behind when it fails.
final class ImageAdjustmentFileRenderTests {
    private let directory: URL
    private let renderer = ImageAdjustmentRenderer()
    private let brighter = ImageAdjustmentDescription(light: .init(exposure: 1))

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spfk-image-file-render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Reading

    private func destination(for source: URL) -> URL {
        directory.appendingPathComponent("rendered-\(source.lastPathComponent)")
    }

    private func properties(_ url: URL) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    private func orientation(_ url: URL) throws -> Int {
        try properties(url)[kCGImagePropertyOrientation as String] as? Int ?? 1
    }

    private func captureDate(_ url: URL) throws -> String? {
        (try properties(url)[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifDateTimeOriginal as String] as? String
    }

    private func latitude(_ url: URL) throws -> Double? {
        (try properties(url)[kCGImagePropertyGPSDictionary as String] as? [String: Any])?[kCGImagePropertyGPSLatitude as String] as? Double
    }

    private func keywords(_ url: URL) throws -> [String] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))

        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "dc:subject" as CFString),
              let values = CGImageMetadataTagCopyValue(tag) as? [CGImageMetadataTag]
        else { return [] }

        return values.compactMap { CGImageMetadataTagCopyValue($0) as? String }.sorted()
    }

    private func decode(_ url: URL) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func meanLuminance(_ url: URL) throws -> Double {
        try #require(ImageStatistics(try decode(url))).meanLuminance
    }

    private func uprightDecode(_ url: URL) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = CIImage(cgImageSource: source, index: 0, options: [.applyOrientationProperty: true])
        return try #require(CIContext().createCGImage(image, from: image.extent))
    }

    /// Mean luminance of each quadrant, top-left first, row by row.
    private func quadrantLuminances(_ image: CGImage) throws -> [Double] {
        let half = CGSize(width: image.width / 2, height: image.height / 2)

        return try [CGPoint(x: 0, y: 0), CGPoint(x: half.width, y: 0), CGPoint(x: 0, y: half.height), CGPoint(x: half.width, y: half.height)]
            .map { origin in
                let quadrant = try #require(image.cropping(to: CGRect(origin: origin, size: half)))
                return try #require(ImageStatistics(quadrant)).meanLuminance
            }
    }

    /// The size the file displays at, its orientation applied.
    private func uprightSize(_ url: URL) throws -> CGSize {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
        ]
        let thumbnail = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary))
        return CGSize(width: thumbnail.width, height: thumbnail.height)
    }

    // MARK: - Fixtures

    @Test(arguments: [UTType.jpeg, .heic])
    func taggedFixturesCarryWhatTheTestsRelyOn(type: UTType) async throws {
        let url = try await AdjustmentFileFixtures.tagged(type, orientation: 6, in: directory)

        #expect(try orientation(url) == 6)
        #expect(try captureDate(url) == AdjustmentFileFixtures.captureDate)
        #expect(try latitude(url) == AdjustmentFileFixtures.latitude)
        #expect(try keywords(url) == AdjustmentFileFixtures.keywords)

        let size = try uprightSize(url)
        #expect(size.height > size.width, "orientation 6 should display songbird portrait")
    }

    @Test(arguments: [UTType.jpeg, .heic, AdjustmentFileFixtures.avif], AdjustmentFileFixtures.GainMapFormat.allCases)
    func gainMapFixturesCarryOnlyTheirOwnFormat(type: UTType, format: AdjustmentFileFixtures.GainMapFormat) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let directory = directory
        let url = try await AdjustmentFileFixtures.gainMapped(type, format: format, in: directory)

        for other in AdjustmentFileFixtures.GainMapFormat.allCases {
            #expect((other.info(url) != nil) == (other == format), "\(other)")
        }
    }

    // MARK: - Pixels

    @Test func theAdjustmentIsInTheWrittenPixels() async throws {
        let source = try await AdjustmentFileFixtures.tagged(.jpeg, orientation: 1, in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try meanLuminance(output) > meanLuminance(source) + 20)
    }

    @Test func transparencySurvives() async throws {
        let source = try AdjustmentFileFixtures.halfTransparentPNG(in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        let image = try decode(output)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))

        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }

        let row = image.height / 2
        let alpha = { (x: Int) in pixels[(row * image.width + x) * 4 + 3] }

        #expect(alpha(image.width / 8) == 255)
        #expect(alpha(image.width * 7 / 8) == 0)
    }

    @Test func grayscaleStaysGrayscale() async throws {
        let source = try AdjustmentFileFixtures.grayJPEG(in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try properties(output)[kCGImagePropertyColorModel as String] as? String == kCGImagePropertyColorModelGray as String)
        #expect(try meanLuminance(output) > meanLuminance(source) + 20)
    }

    @Test(arguments: [UTType.png, .tiff])
    func sixteenBitDepthSurvives(type: UTType) async throws {
        let source = try AdjustmentFileFixtures.sixteenBit(type, in: directory)
        let depth = try #require(try properties(source)[kCGImagePropertyDepth as String] as? Int)
        try #require(depth == 16)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try properties(output)[kCGImagePropertyDepth as String] as? Int == depth)
    }

    @Test func qualityReachesTheEncoder() async throws {
        let source = try await AdjustmentFileFixtures.tagged(.jpeg, orientation: 1, in: directory)
        let low = directory.appendingPathComponent("low-quality.jpg")
        let high = directory.appendingPathComponent("high-quality.jpg")

        try await renderer.renderFile(brighter, source: source, destination: low, quality: 0.3)
        try await renderer.renderFile(brighter, source: source, destination: high, quality: 1)

        let size = { (url: URL) throws -> Int in
            try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        }

        #expect(try size(low) < size(high))
    }

    // MARK: - What the file keeps

    @Test(arguments: [UTType.jpeg, .heic, AdjustmentFileFixtures.avif])
    func metadataSurvives(type: UTType) async throws {
        let source = try await AdjustmentFileFixtures.tagged(type, orientation: 1, in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try captureDate(output) == AdjustmentFileFixtures.captureDate)
        #expect(try latitude(output) == AdjustmentFileFixtures.latitude)
        #expect(try keywords(output) == AdjustmentFileFixtures.keywords)
    }

    /// Catches the undocumented orientation option changing behavior: a HEIC written without it reads
    /// back as 1 and displays sideways.
    @Test(arguments: [UTType.jpeg, .heic], [6, 8])
    func orientationRoundTrips(type: UTType, orientation expected: Int) async throws {
        let source = try await AdjustmentFileFixtures.tagged(type, orientation: expected, in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try orientation(output) == expected)
        #expect(try uprightSize(output) == uprightSize(source))
    }

    @Test(arguments: [UTType.jpeg, .heic, AdjustmentFileFixtures.avif], AdjustmentFileFixtures.GainMapFormat.allCases)
    func aGainMapIsCarried(type: UTType, format: AdjustmentFileFixtures.GainMapFormat) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let directory = directory
        let source = try await AdjustmentFileFixtures.gainMapped(type, format: format, in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(format.info(output) != nil)
    }

    /// ImageIO reads an AVIF's orientation and cannot write one, so Save turns the pixels instead.
    @Test func anAVIFsOrientationIsWrittenIntoItsPixels() async throws {
        let source = TestBundleResources.shared.orientation_8_avif
        let output = destination(for: source)
        let slight = ImageAdjustmentDescription(light: .init(exposure: 0.01))
        try #require(try orientation(source) == 8)

        try await renderer.renderFile(slight, source: source, destination: output)

        #expect(try orientation(output) == 1)
        #expect(try properties(output)[kCGImagePropertyPixelWidth as String] as? Int == 226)
        #expect(try properties(output)[kCGImagePropertyPixelHeight as String] as? Int == 400)

        let expected = try quadrantLuminances(try uprightDecode(source))
        let written = try quadrantLuminances(try decode(output))

        for (a, b) in zip(expected, written) {
            #expect(abs(a - b) < 6, "quadrants \(expected) against \(written)")
        }
    }

    @Test func anUprightAVIFIsWrittenAsBefore() async throws {
        let source = try await AdjustmentFileFixtures.tagged(AdjustmentFileFixtures.avif, orientation: 1, in: directory)
        let output = destination(for: source)

        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try orientation(output) == 1)
        #expect(try decode(output).width == decode(source).width)
        #expect(try decode(output).height == decode(source).height)
    }

    @Test func heicNamedHeifIsWritten() async throws {
        let heic = try await AdjustmentFileFixtures.tagged(.heic, orientation: 1, in: directory)
        let source = directory.appendingPathComponent("named.heif")
        try FileManager.default.moveItem(at: heic, to: source)

        let sourceRef = try #require(CGImageSourceCreateWithURL(source as CFURL, nil))
        try #require(CGImageSourceGetType(sourceRef) as String? == UTType.heif.identifier)

        let output = destination(for: source)
        try await renderer.renderFile(brighter, source: source, destination: output)

        #expect(try meanLuminance(output) > meanLuminance(source) + 20)
    }

    // MARK: - Refusals

    /// The read-back check removes what it wrote and never touches the source.
    @Test func aReadBackMismatchLeavesNothingBehind() async throws {
        let source = try await AdjustmentFileFixtures.tagged(.heic, orientation: 6, in: directory)
        let bytes = try Data(contentsOf: source)
        let output = destination(for: source)
        let brighter = brighter

        await #expect(throws: ImageAdjustmentRenderError.readBackMismatch) {
            try await BlockingCallLimiter.shared.run {
                try ImageAdjustmentRenderer().renderFile(brighter, source: source, destination: output, quality: 0.9, expectedOrientation: 1)
            }
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test func aMultiPageFileIsRefused() async throws {
        let source = try AdjustmentFileFixtures.twoPageTIFF(in: directory)
        let output = destination(for: source)

        await #expect(throws: ImageAdjustmentRenderError.multipleImages) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func aSpatialPhotoIsRefused() async throws {
        let source = try await AdjustmentFileFixtures.stereoPairHEIC(in: directory)
        let output = destination(for: source)

        await #expect(throws: ImageAdjustmentRenderError.spatialPhoto) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func anExistingDestinationIsLeftAlone() async throws {
        let source = try await AdjustmentFileFixtures.tagged(.jpeg, orientation: 1, in: directory)
        let output = destination(for: source)
        let occupant = Data("occupied".utf8)
        try occupant.write(to: output)

        await #expect(throws: ImageAdjustmentRenderError.destinationExists) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(try Data(contentsOf: output) == occupant)
    }

    @Test func aCMYKFileIsRefused() async throws {
        let source = try AdjustmentFileFixtures.cmykTIFF(in: directory)
        try #require(try properties(source)[kCGImagePropertyColorModel as String] as? String == kCGImagePropertyColorModelCMYK as String)
        let output = destination(for: source)

        await #expect(throws: ImageAdjustmentRenderError.unsupportedColorModel) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    /// Core Image reads an indexed file as RGB, so without the refusal it would be written back as truecolor.
    @Test func anIndexedFileIsRefused() async throws {
        let source = try AdjustmentFileFixtures.indexedPNG(in: directory)
        try #require(try properties(source)[kCGImagePropertyIsIndexed as String] as? Bool == true)
        let output = destination(for: source)

        await #expect(throws: ImageAdjustmentRenderError.unsupportedColorModel) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func aFormatImageIOCannotWriteIsRefused() async throws {
        let source = TestBundleResources.shared.sharksandwich_webp
        let reader = try #require(CGImageSourceCreateWithURL(source as CFURL, nil))
        let sourceType = try #require(CGImageSourceGetType(reader)) as String
        let output = destination(for: source)

        await #expect(throws: ImageAdjustmentRenderError.unwritableType(sourceType)) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func aFileThatIsNotAnImageIsRefused() async throws {
        let source = directory.appendingPathComponent("not-an-image.jpg")
        try Data("not an image".utf8).write(to: source)
        let output = destination(for: source)

        await #expect(throws: ImageAdjustmentRenderError.unreadable) {
            try await self.renderer.renderFile(self.brighter, source: source, destination: output)
        }

        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
}
