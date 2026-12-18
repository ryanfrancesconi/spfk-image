// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
import SPFKFileSystem
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// What each metadata scheme keeps, read back through ImageIO, and the gain map carried with it.
@Suite(.tags(.file))
final class ImageFormatConverterMetadataTests: BinTestCase {
    /// Every type that keeps metadata. AVIF, and GIF while metadata is kept, reach the render path.
    static let keepingTypes = [
        UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier,
        "com.adobe.photoshop-image", "public.avif", UTType.gif.identifier,
    ]

    private struct ReadBack {
        let properties: [String: Any]
        let paths: Set<String>

        var exif: [String: Any] { properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:] }
        var gps: [String: Any] { properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:] }
        var orientation: Int { properties[kCGImagePropertyOrientation as String] as? Int ?? 1 }

        var displayedSize: ImageFormatConverter.PixelSize {
            ImageFormatConverter.displayedSize(
                width: properties[kCGImagePropertyPixelWidth as String] as? Int ?? 0,
                height: properties[kCGImagePropertyPixelHeight as String] as? Int ?? 0,
                orientation: orientation
            )
        }

        var hasLocationInXMP: Bool {
            paths.contains { $0.hasPrefix("exif:GPS") || $0.hasPrefix("exifEX:GPS") }
        }
    }

    private func readBack(_ url: URL) throws -> ReadBack {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        var paths = Set<String>()

        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
                let prefix = CGImageMetadataTagCopyPrefix(tag) as String? ?? ""
                let name = CGImageMetadataTagCopyName(tag) as String? ?? ""
                paths.insert("\(prefix):\(name)")
                return true
            }
        }

        return ReadBack(properties: properties, paths: paths)
    }

    private func convert(
        _ input: URL,
        to identifier: String,
        _ metadata: ImageMetadataCopyScheme,
        maxPixelSize: Int? = nil,
        conflictScheme: FileConflictScheme = .overwrite
    ) async throws -> URL {
        let type = try #require(UTType(identifier))
        let output = bin.appending(component: "\(metadata.rawValue)-\(maxPixelSize ?? 0)", directoryHint: .notDirectory)
            .appendingPathExtension(for: type)

        let options = ImageConversionOptions(
            format: identifier, sizeLimit: maxPixelSize.map { .longEdge(pixels: $0) }, conflictScheme: conflictScheme, metadata: metadata
        )

        return try await ImageFormatConverter(
            source: ImageConversionSource(input: input, output: output, options: options)
        ).convert().output
    }

    /// A rotated source with every field, the fields and its Finder tags asserted before use.
    private func taggedSource() throws -> (url: URL, readBack: ReadBack) {
        let url = try ConversionFixtures.fields(orientation: 6, in: bin)
        #if os(macOS)
        try url.set(tagNames: ConversionFixtures.finderTags)
        #endif

        let source = try readBack(url)
        try #require(source.exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == ConversionFixtures.timeZoneOffset)
        try #require(source.gps.isNotEmpty)
        try #require(source.paths.isSuperset(of: [
            "dc:subject", "photoshop:LabelColor", "Iptc4xmpCore:AltTextAccessibility", "exifEX:GPSHPositioningError",
        ]))
        #if os(macOS)
        try #require(Set(url.tagNames) == Set(ConversionFixtures.finderTags))
        #endif

        return (url, source)
    }

    // MARK: - Schemes

    @Test(arguments: keepingTypes)
    func copyAllKeepsEveryField(identifier: String) async throws {
        let source = try taggedSource()
        let output = try await convert(source.url, to: identifier, .copyAll)
        let written = try readBack(output)

        #expect(written.displayedSize == source.readBack.displayedSize)
        #expect(written.exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == AdjustmentFileFixtures.captureDate)
        #expect(written.gps.isNotEmpty)
        #expect(written.paths.isSuperset(of: ["dc:subject", "photoshop:LabelColor", "Iptc4xmpCore:AltTextAccessibility"]))
        #if os(macOS)
        #expect(Set(output.tagNames) == Set(ConversionFixtures.finderTags))
        #endif

        // PSD holds XMP only through a metadata rewrite, and that rewrite drops the offsets.
        if identifier != "com.adobe.photoshop-image" {
            #expect(written.exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == ConversionFixtures.timeZoneOffset)
        }
    }

    @Test(arguments: keepingTypes)
    func copyAllExceptLocationRemovesOnlyTheLocation(identifier: String) async throws {
        let source = try taggedSource()
        let output = try await convert(source.url, to: identifier, .copyAllExceptLocation)
        let written = try readBack(output)

        #expect(written.gps.isEmpty)
        #expect(!written.hasLocationInXMP)
        #expect(written.exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == AdjustmentFileFixtures.captureDate)
        #expect(written.paths.isSuperset(of: ["dc:subject", "photoshop:LabelColor", "Iptc4xmpCore:AltTextAccessibility"]))
        #if os(macOS)
        #expect(Set(output.tagNames) == Set(ConversionFixtures.finderTags))
        #endif
    }

    @Test(arguments: keepingTypes)
    func stripAllKeepsOnlyTheImage(identifier: String) async throws {
        let source = try taggedSource()
        let output = try await convert(source.url, to: identifier, .stripAll)
        let written = try readBack(output)

        #expect(written.displayedSize == source.readBack.displayedSize)
        #expect(written.exif[kCGImagePropertyExifDateTimeOriginal as String] == nil)
        #expect(written.gps.isEmpty)
        #expect(!written.hasLocationInXMP)
        #expect(written.paths.isDisjoint(with: ["dc:subject", "photoshop:LabelColor", "Iptc4xmpCore:AltTextAccessibility"]))
        #if os(macOS)
        #expect(output.tagNames.isEmpty)
        #endif
    }

    /// A resize into JPEG goes through the render path, which must honor the scheme as the transcode does.
    @Test(arguments: ImageMetadataCopyScheme.allCases)
    func aResizedJPEGHonorsTheScheme(metadata: ImageMetadataCopyScheme) async throws {
        let source = try taggedSource()
        let written = try await readBack(convert(source.url, to: UTType.jpeg.identifier, metadata, maxPixelSize: 400))

        #expect(written.paths.contains("photoshop:LabelColor") == (metadata != .stripAll))
        #expect(written.gps.isEmpty == (metadata != .copyAll))
    }

    #if os(macOS)
    /// The replaced file's own tags are not carried into its replacement.
    @Test func replacingATaggedOutputUnderStripAllLeavesNoTags() async throws {
        let source = try taggedSource()
        let first = try await convert(source.url, to: UTType.heic.identifier, .copyAll)
        try #require(first.tagNames.isNotEmpty)

        let stripped = bin.appending(component: "\(ImageMetadataCopyScheme.stripAll.rawValue)-0", directoryHint: .notDirectory)
            .appendingPathExtension(for: .heic)
        try FileManager.default.copyItem(at: first, to: stripped)
        try #require(stripped.tagNames.isNotEmpty)

        let output = try await convert(source.url, to: UTType.heic.identifier, .stripAll)

        #expect(output == stripped)
        #expect(output.tagNames.isEmpty)
    }
    #endif

    @Test func anUnreadableSourceIsRefusedWithAReason() async throws {
        let input = bin.appending(component: "broken.jpg", directoryHint: .notDirectory)
        try Data("not an image".utf8).write(to: input)

        await #expect(throws: ImageConversionError.unreadable(input)) {
            try await self.convert(input, to: UTType.heic.identifier, .copyAll)
        }
    }

    /// SVG renders through `SVGImage` elsewhere, but Convert reads pixels through ImageIO.
    @Test func anSVGSourceIsUnreadable() async throws {
        let input = bin.appending(component: "icon.svg", directoryHint: .notDirectory)
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>"#.utf8).write(to: input)

        await #expect(throws: ImageConversionError.unreadable(input)) {
            try await self.convert(input, to: UTType.png.identifier, .copyAll)
        }
    }

    // MARK: - Gain maps

    @Test(arguments: [UTType.jpeg.identifier, UTType.heic.identifier, "public.avif"], AdjustmentFileFixtures.GainMapFormat.allCases)
    func stripAllKeepsTheGainMap(identifier: String, format: AdjustmentFileFixtures.GainMapFormat) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await AdjustmentFileFixtures.gainMapped(.heic, format: format, in: bin)
        let output = try await convert(input, to: identifier, .stripAll)

        #expect(format.info(output) != nil)
    }

    @Test(arguments: AdjustmentFileFixtures.GainMapFormat.allCases)
    func aResizedJPEGKeepsItsGainMap(format: AdjustmentFileFixtures.GainMapFormat) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await AdjustmentFileFixtures.gainMapped(.jpeg, format: format, in: bin)
        let output = try await convert(input, to: UTType.jpeg.identifier, .copyAll, maxPixelSize: 400)

        #expect(format.info(output) != nil)
    }

    /// AVIF renders upright, so a rotated source's gain map has to turn with its pixels or it lights the wrong areas.
    @Test(arguments: AdjustmentFileFixtures.GainMapFormat.allCases)
    func aRotatedGainMapTurnsWithTheImage(format: AdjustmentFileFixtures.GainMapFormat) async throws {
        guard #available(macOS 15, iOS 18, *) else { return }

        let input = try await ConversionFixtures.rotatedGainMap(orientation: 6, format: format, in: bin)
        let sourceMap = try #require(format.info(input))
        let sourceDescription = try #require(sourceMap[kCGImageAuxiliaryDataInfoDataDescription as String] as? [String: Any])
        let sourceWidth = try #require(sourceDescription["Width"] as? Int)
        let sourceHeight = try #require(sourceDescription["Height"] as? Int)
        try #require(sourceWidth != sourceHeight)

        let output = try await convert(input, to: "public.avif", .copyAll)
        let writtenMap = try #require(format.info(output))
        let writtenDescription = try #require(writtenMap[kCGImageAuxiliaryDataInfoDataDescription as String] as? [String: Any])

        #expect(try readBack(output).orientation == 1)
        #expect(writtenDescription["Width"] as? Int == sourceHeight)
        #expect(writtenDescription["Height"] as? Int == sourceWidth)
    }
}
