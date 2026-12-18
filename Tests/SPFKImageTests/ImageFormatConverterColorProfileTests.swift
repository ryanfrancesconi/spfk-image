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

/// What each ``ImageColorProfile`` writes: the profile, the EXIF tag stating it, and the pixels.
@Suite(.tags(.file, .conversion))
final class ImageFormatConverterColorProfileTests: BinTestCase {
    static let types = [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier, "public.avif"]
    static let targets: [ImageColorProfile] = [.srgb, .displayP3, .adobeRGB]

    /// The profile name ImageIO reads back for each target.
    static func profileName(_ profile: ImageColorProfile) -> String? {
        switch profile {
        case .keep: nil
        case .srgb: "sRGB IEC61966-2.1"
        case .displayP3: "Display P3"
        case .adobeRGB: "Adobe RGB (1998)"
        }
    }

    static func spaceName(_ profile: ImageColorProfile) -> CFString {
        switch profile {
        case .keep, .srgb: CGColorSpace.sRGB
        case .displayP3: CGColorSpace.displayP3
        case .adobeRGB: CGColorSpace.adobeRGB1998
        }
    }

    private struct ReadBack {
        let properties: [String: Any]
        let image: CGImage
        let metadata: CGImageMetadata?

        var profileName: String? { properties[kCGImagePropertyProfileName as String] as? String }
        var colorModel: String? { properties[kCGImagePropertyColorModel as String] as? String }

        var exifColorSpace: Int? {
            (properties[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifColorSpace as String] as? Int
        }

        var iccProfileProperty: String? {
            metadata.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "photoshop:ICCProfile" as CFString) as String? }
        }
    }

    private func readBack(_ url: URL) throws -> ReadBack {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try ReadBack(
            properties: #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]),
            image: #require(CGImageSourceCreateImageAtIndex(source, 0, nil)),
            metadata: CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        )
    }

    private func convert(
        _ input: URL,
        to identifier: String,
        _ profile: ImageColorProfile,
        metadata: ImageMetadataCopyScheme = .copyAll,
        name: String? = nil,
        formats: ImageConversionFormats = ImageConversionFormats()
    ) async throws -> URL {
        let type = try #require(UTType(identifier))
        let output = bin.appending(component: name ?? "\(input.deletingPathExtension().lastPathComponent)-\(profile.rawValue)", directoryHint: .notDirectory)
            .appendingPathExtension(for: type)
        let options = ImageConversionOptions(format: identifier, metadata: metadata, colorProfile: profile)

        return try await ImageFormatConverter(
            source: ImageConversionSource(input: input, output: output, options: options), formats: formats
        ).convert().output
    }

    private func p3Source() async throws -> URL {
        try await ColorProfileFixtures.photo(in: CGColorSpace.displayP3, exifColorSpace: 65535, name: "p3", in: bin)
    }

    // MARK: - Targets

    @Test(arguments: types, targets)
    func aP3SourceIsWrittenInTheTarget(identifier: String, profile: ImageColorProfile) async throws {
        let input = try await p3Source()
        let source = try readBack(input)
        try #require(source.profileName == "Display P3")

        let written = try readBack(try await convert(input, to: identifier, profile))

        #expect(written.profileName == Self.profileName(profile))

        if profile == .srgb {
            #expect(written.exifColorSpace == 1)
        } else {
            // JPEG omits the tag for any space but sRGB.
            #expect(written.exifColorSpace != 1)
        }

        // A ColorSync draw of the source into the target, against the decoded output, through a lossy encode.
        let difference = try ColorProfileFixtures.meanDifference(written.image, source.image, in: Self.spaceName(profile))
        #expect(difference < 3, "mean difference \(difference)")
    }

    /// `songbird.jpg` says nothing of its space, which ImageIO decodes as sRGB.
    @Test(arguments: types)
    func anUntaggedSourceIsWrittenAsSRGBThatSaysSo(identifier: String) async throws {
        let input = TestBundleResources.shared.songbird
        try #require(readBack(input).exifColorSpace == nil)

        let written = try readBack(try await convert(input, to: identifier, .srgb))

        #expect(written.profileName == Self.profileName(.srgb))
        #expect(written.exifColorSpace == 1)
    }

    @Test func anEncoderIsHandedPixelsAndEXIFInTheTarget() async throws {
        let encoder = CapturingEncoder()
        let input = try await p3Source()

        for profile in Self.targets {
            _ = try await convert(input, to: UTType.webP.identifier, profile, formats: ImageConversionFormats(encoders: [encoder]))

            let handed = try #require(encoder.inputs.last)
            let expected = try #require(profile.colorSpace?.copyICCData() as Data?)

            #expect(try handed.rgbaPixels(bitsPerComponent: 8).iccProfile == expected, "\(profile)")
            #expect(try exifColorSpace(of: #require(handed.exif)) == (profile == .srgb ? 1 : 65535), "\(profile)")
        }
    }

    /// Under Keep Original a gray image is drawn as sRGB for an encoder, so its tag says sRGB.
    @Test func aGraySourceEncodedUnderKeepIsTaggedSRGB() async throws {
        let encoder = CapturingEncoder()
        let input = try AdjustmentFileFixtures.grayJPEG(in: bin)

        _ = try await convert(input, to: UTType.webP.identifier, .keep, formats: ImageConversionFormats(encoders: [encoder]))

        #expect(try exifColorSpace(of: #require(encoder.inputs.last?.exif)) == 1)
    }

    // MARK: - Sources

    @Test func aSourceAlreadyInTheTargetKeepsItsProfileAndTag() async throws {
        let input = try await p3Source()
        let source = try readBack(input)
        let written = try readBack(try await convert(input, to: UTType.png.identifier, .displayP3))

        #expect(written.profileName == "Display P3")
        #expect(written.exifColorSpace == source.exifColorSpace)
    }

    @Test func onlyASourceThatSaysItIsInTheTargetSkipsTheRender() async throws {
        let declared = try await ColorProfileFixtures.photo(in: CGColorSpace.sRGB, exifColorSpace: 1, name: "srgb", in: bin)
        let p3 = try await p3Source()

        func converts(_ input: URL, _ profile: ImageColorProfile) throws -> Bool {
            let source = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
            let converter = ImageFormatConverter(
                source: ImageConversionSource(input: input, output: input, options: ImageConversionOptions(colorProfile: profile))
            )
            return converter.convertsColor(into: profile.colorSpace, source, index: 0, properties: properties)
        }

        #expect(try !converts(declared, .srgb))
        #expect(try converts(TestBundleResources.shared.songbird, .srgb))
        #expect(try !converts(p3, .displayP3))
        #expect(try converts(p3, .adobeRGB))
        #expect(try !converts(p3, .keep))
    }

    @Test func aGraySourceStaysGray() async throws {
        let input = try AdjustmentFileFixtures.grayJPEG(in: bin)
        let written = try readBack(try await convert(input, to: UTType.jpeg.identifier, .adobeRGB))

        #expect(written.colorModel == kCGImagePropertyColorModelGray as String)
    }

    @Test func aCMYKSourceIsWrittenInTheTarget() async throws {
        let input = try AdjustmentFileFixtures.cmykTIFF(in: bin)
        let written = try readBack(try await convert(input, to: UTType.jpeg.identifier, .adobeRGB))

        #expect(written.colorModel == kCGImagePropertyColorModelRGB as String)
        #expect(written.profileName == Self.profileName(.adobeRGB))
    }

    /// GIF reads back sRGB whatever is written, so the setting is ignored.
    @Test func aTypeThatHoldsNoProfileIgnoresTheTarget() async throws {
        let input = try await p3Source()
        let kept = try readBack(try await convert(input, to: UTType.gif.identifier, .keep, name: "keep"))
        let converted = try readBack(try await convert(input, to: UTType.gif.identifier, .adobeRGB, name: "adobe"))

        #expect(try ColorProfileFixtures.meanDifference(kept.image, converted.image, in: CGColorSpace.sRGB) == 0)
    }

    // MARK: - Metadata

    @Test func theICCProfilePropertyGoesWithAChangeOfSpace() async throws {
        let input = try await ColorProfileFixtures.photo(
            in: CGColorSpace.displayP3, exifColorSpace: 65535, iccProfileProperty: true, name: "named", in: bin
        )
        try #require(readBack(input).iccProfileProperty == ColorProfileFixtures.iccProfileName)

        let converted = try readBack(try await convert(input, to: UTType.jpeg.identifier, .srgb))
        // AVIF always renders, here in the source's own space.
        let kept = try readBack(try await convert(input, to: "public.avif", .keep))

        #expect(converted.iccProfileProperty == nil)
        #expect(kept.iccProfileProperty == ColorProfileFixtures.iccProfileName)
    }

    /// A render that keeps the source's space still states it, where the source said nothing.
    @Test func aRenderUnderKeepStatesTheSpace() async throws {
        let written = try readBack(try await convert(TestBundleResources.shared.songbird, to: "public.avif", .keep))

        #expect(written.exifColorSpace == 1)
    }

    @Test(arguments: [UTType.heic.identifier, UTType.jpeg.identifier])
    func stripAllStillStatesTheTarget(identifier: String) async throws {
        let input = try await p3Source()
        let adobe = try readBack(try await convert(input, to: identifier, .adobeRGB, metadata: .stripAll, name: "adobe"))
        let sRGB = try readBack(try await convert(input, to: identifier, .srgb, metadata: .stripAll, name: "srgb"))

        #expect(adobe.profileName == Self.profileName(.adobeRGB))
        #expect(sRGB.profileName == Self.profileName(.srgb))
        #expect(sRGB.exifColorSpace == 1)
    }

    // MARK: - Helpers

    private final class CapturingEncoder: ImageFileEncoder, @unchecked Sendable {
        var type: UTType { .webP }
        var maxPixelSize: Int? { nil }
        var usesQuality: Bool { false }
        var inputs: [ImageFileEncoderInput] = []

        /// PNG, which ImageIO reads back as whatever type was claimed.
        func encode(_ input: ImageFileEncoderInput) throws -> Data {
            inputs.append(input)
            let data = NSMutableData()

            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw ImageConversionError.encodeFailed(type.identifier)
            }

            CGImageDestinationAddImage(destination, input.image, nil)

            guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodeFailed(type.identifier) }
            return data as Data
        }
    }

    /// The `ColorSpace` an EXIF block states, read through a JPEG carrying it.
    private func exifColorSpace(of exif: Data) throws -> Int? {
        let payload = Data("Exif".utf8) + Data([0, 0]) + exif
        let length = payload.count + 2
        let segment = Data([0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)]) + payload
        let placeholder = ImageFormatConverter.placeholderJPEG
        let jpeg = placeholder.prefix(2) + segment + placeholder.dropFirst(2)

        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        return (properties[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifColorSpace as String] as? Int
    }
}
