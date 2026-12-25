// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
import SPFKFileSystem
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// A decoded image written with capture metadata and read back through ImageIO.
@Suite(.tags(.file, .conversion))
final class StillImageWriterTests: BinTestCase {
    static let identifiers = [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier]

    /// 2026-08-02 12:00:01.250 at -03:30, in the south west, below sea level.
    static let capture = StillImageMetadata(
        dateTimeOriginal: Date(timeIntervalSince1970: 1_785_684_601.25), timeZoneOffset: -12600,
        latitude: -45.5152, longitude: -122.6784, altitude: -12.5,
        make: "Spongefork", model: "SPFKTestFixture", software: "Test Software"
    )

    /// Writes a JPEG holding the EXIF block it is handed, whatever the type it claims.
    private struct EXIFEncoder: ImageFileEncoder {
        var type: UTType { .webP }
        var usesQuality: Bool { false }
        var maxPixelSize: Int?
        var fails = false

        func encode(_ input: ImageFileEncoderInput) throws -> Data {
            guard !fails else { throw ImageConversionError.encodeFailed(type.identifier) }

            let data = NSMutableData()

            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw ImageConversionError.encodeFailed(type.identifier)
            }

            CGImageDestinationAddImage(destination, input.image, nil)

            guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodeFailed(type.identifier) }

            let jpeg = data as Data
            let payload = Data("Exif".utf8) + Data([0, 0]) + (input.exif ?? Data())
            let length = payload.count + 2

            return jpeg.prefix(2) + Data([0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)]) + payload + jpeg.dropFirst(2)
        }
    }

    // MARK: - Helpers

    /// 64 × 48 at 16 bits in Display P3.
    private func image() throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: 64, height: 48, bitsPerComponent: 16, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGImageByteOrderInfo.order16Little.rawValue
        ))

        context.setFillColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return try #require(context.makeImage())
    }

    private func write(
        _ options: ImageConversionOptions,
        named name: String = "still",
        encoder: EXIFEncoder? = nil,
        finderTagsSource: URL? = nil
    ) async throws -> URL {
        try await StillImageWriter(
            image: image(), metadata: Self.capture, output: bin.appending(component: name, directoryHint: .notDirectory),
            options: options, formats: ImageConversionFormats(encoders: encoder.map { [$0] } ?? []), finderTagsSource: finderTagsSource
        ).write()
    }

    private func dictionary(_ key: CFString, _ url: URL) throws -> [String: Any] {
        try ResolutionCopyFixtures.properties(url)[key as String] as? [String: Any] ?? [:]
    }

    private func size(_ url: URL) throws -> [Int?] {
        let properties = try ResolutionCopyFixtures.properties(url)
        return [properties[kCGImagePropertyPixelWidth as String] as? Int, properties[kCGImagePropertyPixelHeight as String] as? Int]
    }

    private func string(_ metadata: CGImageMetadata?, _ key: CFString) -> String? {
        metadata
            .flatMap { CGImageMetadataCopyTagMatchingImageProperty($0, kCGImagePropertyExifDictionary, key) }
            .flatMap { CGImageMetadataTagCopyValue($0) as? String }
    }

    // MARK: - Metadata

    @Test(arguments: identifiers)
    func copyAllReadsBackEveryField(identifier: String) async throws {
        let url = try await write(ImageConversionOptions(format: identifier))

        let exif = try dictionary(kCGImagePropertyExifDictionary, url)
        #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:08:02 12:00:01")
        #expect(exif[kCGImagePropertyExifDateTimeDigitized as String] as? String == "2026:08:02 12:00:01")
        #expect(exif[kCGImagePropertyExifSubsecTimeOriginal as String] as? String == "250")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == "-03:30")
        #expect(exif[kCGImagePropertyExifOffsetTimeDigitized as String] as? String == "-03:30")

        let gps = try dictionary(kCGImagePropertyGPSDictionary, url)
        let latitude = try #require(gps[kCGImagePropertyGPSLatitude as String] as? Double)
        let longitude = try #require(gps[kCGImagePropertyGPSLongitude as String] as? Double)
        let altitude = try #require(gps[kCGImagePropertyGPSAltitude as String] as? Double)
        #expect(abs(latitude - 45.5152) < 0.0001)
        #expect(gps[kCGImagePropertyGPSLatitudeRef as String] as? String == "S")
        #expect(abs(longitude - 122.6784) < 0.0001)
        #expect(gps[kCGImagePropertyGPSLongitudeRef as String] as? String == "W")
        #expect(abs(altitude - 12.5) < 0.01)
        #expect(gps[kCGImagePropertyGPSAltitudeRef as String] as? Int == 1)

        let tiff = try dictionary(kCGImagePropertyTIFFDictionary, url)
        #expect(tiff[kCGImagePropertyTIFFMake as String] as? String == "Spongefork")
        #expect(tiff[kCGImagePropertyTIFFModel as String] as? String == "SPFKTestFixture")
        #expect(tiff[kCGImagePropertyTIFFSoftware as String] as? String == "Test Software")
    }

    @Test(arguments: identifiers)
    func theOtherSchemesRemoveWhatTheyName(identifier: String) async throws {
        let unlocated = try await write(ImageConversionOptions(format: identifier, metadata: .copyAllExceptLocation), named: "unlocated")
        #expect(try !ResolutionCopyFixtures.statesLocation(unlocated))
        #expect(try ResolutionCopyFixtures.exif(unlocated)[kCGImagePropertyExifDateTimeOriginal as String] != nil)

        let stripped = try await write(ImageConversionOptions(format: identifier, metadata: .stripAll), named: "stripped")
        let exif = try ResolutionCopyFixtures.exif(stripped)
        let tiff = try dictionary(kCGImagePropertyTIFFDictionary, stripped)
        #expect(try !ResolutionCopyFixtures.statesLocation(stripped))
        #expect(!exif.keys.contains { $0.contains("Time") })
        #expect(tiff[kCGImagePropertyTIFFMake as String] == nil)
        #expect(tiff[kCGImagePropertyTIFFModel as String] == nil)
        #expect(tiff[kCGImagePropertyTIFFSoftware as String] == nil)
    }

    /// A date that rounds up to the next second carries into it, and one without an offset is written in UTC.
    @Test func theDateRoundsIntoTheNextSecondAndNeedsNoOffset() {
        let metadata = StillImageMetadata(dateTimeOriginal: Date(timeIntervalSince1970: 1_785_684_601.9997)).imageMetadata(scheme: .copyAll)

        #expect(string(metadata, kCGImagePropertyExifDateTimeOriginal) == "2026:08:02 15:30:02")
        #expect(string(metadata, kCGImagePropertyExifSubsecTimeOriginal) == "000")
        #expect(string(metadata, kCGImagePropertyExifOffsetTimeOriginal) == nil)
    }

    // MARK: - Pixels

    /// The PNG keeps the image's depth and space through the resize.
    @Test func aSizeLimitReducesAndNeverEnlarges() async throws {
        let format = UTType.png.identifier
        let reduced = try await write(ImageConversionOptions(format: format, sizeLimit: .longEdge(pixels: 32)), named: "reduced")
        let properties = try ResolutionCopyFixtures.properties(reduced)

        #expect(try size(reduced) == [32, 24])
        #expect(properties[kCGImagePropertyDepth as String] as? Int == 16)
        #expect(properties[kCGImagePropertyProfileName as String] as? String == "Display P3")

        let kept = try await write(ImageConversionOptions(format: format, sizeLimit: .longEdge(pixels: 200)), named: "kept")
        #expect(try size(kept) == [64, 48])
    }

    @Test(arguments: identifiers)
    func theColorProfileAndResolutionAreWritten(identifier: String) async throws {
        let url = try await write(ImageConversionOptions(format: identifier, resolution: 300, colorProfile: .srgb))
        let properties = try ResolutionCopyFixtures.properties(url)
        let resolution = ResolutionFixtures.resolution(of: url)

        #expect(properties[kCGImagePropertyProfileName as String] as? String == ImageFormatConverterColorProfileTests.profileName(.srgb))
        #expect(try abs(#require(resolution.width) - 300) < 0.1)
        #expect(try abs(#require(resolution.height) - 300) < 0.1)
    }

    // MARK: - Encoders

    @Test func anEncoderReceivesTheDateAndIsRefusedAnImageItCannotHold() async throws {
        let options = ImageConversionOptions(format: UTType.webP.identifier)
        let url = try await write(options, encoder: EXIFEncoder())

        #expect(try ResolutionCopyFixtures.exif(url)[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:08:02 12:00:01")

        await #expect(throws: ImageConversionError.exceedsMaxPixelSize(UTType.webP.identifier, 50)) {
            try await self.write(options, named: "refused", encoder: EXIFEncoder(maxPixelSize: 50))
        }
    }

    @Test func aFailedEncodeLeavesNoOutput() async throws {
        await #expect(throws: ImageConversionError.encodeFailed(UTType.webP.identifier)) {
            try await self.write(ImageConversionOptions(format: UTType.webP.identifier), encoder: EXIFEncoder(fails: true))
        }

        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path).isEmpty)
    }

    // MARK: - Placement

    @Test func anExistingOutputFollowsTheConflictScheme() async throws {
        let existing = bin.appending(component: "still.jpg", directoryHint: .notDirectory)
        let contents = Data("existing".utf8)
        try contents.write(to: existing)

        await #expect(throws: ImageConversionError.outputExists(existing)) {
            try await self.write(ImageConversionOptions(conflictScheme: .error), named: "still.jpg")
        }

        let unique = try await write(ImageConversionOptions(conflictScheme: .unique), named: "still.jpg")
        #expect(unique.lastPathComponent == "still_1.jpg")
        #expect(try size(unique) == [64, 48])
        #expect(try Data(contentsOf: existing) == contents)

        let overwritten = try await write(ImageConversionOptions(conflictScheme: .overwrite), named: "still.jpg")
        #expect(overwritten == existing)
        #expect(try size(existing) == [64, 48])
    }

    @Test func aWriteFailingPartwayKeepsTheFileItWasReplacing() async throws {
        let existing = bin.appending(component: "still.jpg", directoryHint: .notDirectory)
        let contents = Data("existing".utf8)
        try contents.write(to: existing)

        await #expect(throws: ImageConversionError.renderFailed) {
            try await ImageFilePlacement.place(at: existing, conflictScheme: .overwrite, finderTagsSource: nil) { url in
                try Data("half".utf8).write(to: url)
                throw ImageConversionError.renderFailed
            }
        }

        #expect(try Data(contentsOf: existing) == contents)
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path) == ["still.jpg"])
    }

    #if os(macOS)
    @Test func finderTagsAreCopiedUnlessStripped() async throws {
        let tagged = try ConversionFixtures.fields(orientation: 1, in: bin)
        try tagged.set(tagNames: ConversionFixtures.finderTags)
        try #require(tagged.tagNames.isNotEmpty)

        let kept = try await write(ImageConversionOptions(), named: "kept", finderTagsSource: tagged)
        let stripped = try await write(ImageConversionOptions(metadata: .stripAll), named: "stripped", finderTagsSource: tagged)

        #expect(kept.tagNames == tagged.tagNames)
        #expect(stripped.tagNames.isEmpty)
    }
    #endif
}
