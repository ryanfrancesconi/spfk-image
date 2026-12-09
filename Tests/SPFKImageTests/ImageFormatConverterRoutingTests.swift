// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// Which path a conversion takes, the sizes it aims for, the offered types and the options' own rules.
struct ImageFormatConverterRoutingTests {
    private let rgb = kCGImagePropertyColorModelRGB as String

    private func route(
        _ identifier: String,
        orientation: Int = 1,
        colorModel: String? = nil,
        resizes: Bool = false,
        resizeTranscodes: Bool = true,
        adjusts: Bool = false,
        convertsColor: Bool = false,
        setsResolution: Bool = false,
        keepsInputType: Bool = false,
        metadata: ImageMetadataCopyScheme = .copyAll,
        sourceType: String? = nil,
        quality: Double = ImageAdjustmentRenderer.defaultFileQuality,
        hasOverlay: Bool = false
    ) throws -> ImageFormatConverter.Route {
        try ImageFormatConverter.route(
            to: #require(UTType(identifier)),
            orientation: orientation,
            colorModel: colorModel ?? rgb,
            resizes: resizes,
            resizeTranscodes: resizeTranscodes,
            adjusts: adjusts,
            convertsColor: convertsColor,
            setsResolution: setsResolution,
            keepsInputType: keepsInputType,
            metadata: metadata,
            sourceType: sourceType,
            quality: quality,
            hasOverlay: hasOverlay
        )
    }

    // MARK: - Color

    /// Every route but the render writes the source's own pixels, so its own space.
    @Test(.tags(.conversion), arguments: [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier])
    func aChangeOfSpaceRenders(identifier: String) throws {
        for metadata in ImageMetadataCopyScheme.allCases {
            #expect(try route(identifier, convertsColor: true, metadata: metadata) == .render)
            #expect(try route(identifier, convertsColor: true, metadata: metadata, sourceType: identifier, quality: 1) == .render)
        }
    }

    @Test(.tags(.conversion)) func anUntaggedSourceIsNotTakenForSRGB() throws {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let adobe = try #require(CGColorSpace(name: CGColorSpace.adobeRGB1998))

        #expect(!ImageFormatConverter.isAlreadyIn(sRGB, space: sRGB, exifColorSpace: nil, hasProfileName: true))
        #expect(ImageFormatConverter.isAlreadyIn(sRGB, space: sRGB, exifColorSpace: 1, hasProfileName: true))
        #expect(ImageFormatConverter.isAlreadyIn(p3, space: p3, exifColorSpace: 65535, hasProfileName: true))
        #expect(!ImageFormatConverter.isAlreadyIn(p3, space: p3, exifColorSpace: nil, hasProfileName: false))
        #expect(!ImageFormatConverter.isAlreadyIn(adobe, space: p3, exifColorSpace: 65535, hasProfileName: true))
        #expect(!ImageFormatConverter.isAlreadyIn(sRGB, space: nil, exifColorSpace: 1, hasProfileName: true))
    }

    @Test(.tags(.conversion)) func grayStaysGrayOnlyWhereTheTypeKeepsIt() throws {
        let gray = try #require(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        let adobe = try #require(CGColorSpace(name: CGColorSpace.adobeRGB1998))

        let kept = ImageFormatConverter.outputColorSpace(source: gray, isRGBOrGray: true, target: adobe, keepsGray: true)
        let converted = ImageFormatConverter.outputColorSpace(source: gray, isRGBOrGray: true, target: adobe, keepsGray: false)

        #expect(kept.map { CFEqual($0, gray) } == true)
        #expect(converted.map { CFEqual($0, adobe) } == true)
    }

    /// Core Image reads CMYK as RGB, so a CMYK source's decoded space is never written.
    @Test(.tags(.conversion)) func aCMYKSourceIsWrittenInTheTargetOrSRGB() throws {
        let decoded = try #require(CGColorSpace(name: CGColorSpace.genericRGBLinear))
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let adobe = try #require(CGColorSpace(name: CGColorSpace.adobeRGB1998))

        let kept = ImageFormatConverter.outputColorSpace(source: decoded, isRGBOrGray: false, target: nil, keepsGray: true)
        let converted = ImageFormatConverter.outputColorSpace(source: decoded, isRGBOrGray: false, target: adobe, keepsGray: true)

        #expect(kept.map { CFEqual($0, sRGB) } == true)
        #expect(converted.map { CFEqual($0, adobe) } == true)
    }

    // MARK: - Copy

    @Test(.tags(.conversion), arguments: [UTType.png.identifier, UTType.tiff.identifier])
    func aLosslessTypeIsCopiedAtAnyQuality(identifier: String) throws {
        #expect(try route(identifier, sourceType: identifier) == .copy)
        #expect(try route(identifier, sourceType: identifier, quality: 0) == .copy)
    }

    @Test(.tags(.conversion), arguments: [UTType.jpeg.identifier, UTType.heic.identifier])
    func aLossyTypeIsCopiedOnlyAtFullQuality(identifier: String) throws {
        #expect(try route(identifier, sourceType: identifier, quality: 1) == .copy)
        #expect(try route(identifier, sourceType: identifier, quality: 0.9) == .transcode)
    }

    @Test(.tags(.conversion)) func anythingToChangeIsNotACopy() throws {
        let jpeg = UTType.jpeg.identifier

        #expect(try route(jpeg, resizes: true, sourceType: jpeg, quality: 1) == .render)
        #expect(try route(jpeg, adjusts: true, sourceType: jpeg, quality: 1) == .render)
        #expect(try route(jpeg, convertsColor: true, sourceType: jpeg, quality: 1) == .render)
        #expect(try route(jpeg, colorModel: kCGImagePropertyColorModelCMYK as String, sourceType: jpeg, quality: 1) == .render)
        #expect(try route(jpeg, sourceType: UTType.png.identifier, quality: 1) == .transcode)
        #expect(try route(jpeg, sourceType: nil, quality: 1) == .transcode)
        #expect(try route(UTType.gif.identifier, metadata: .stripAll, sourceType: UTType.gif.identifier, quality: 1) == .transcode)
    }

    /// A JPEG or HEIC takes a resolution in a lossless copy keeping every field. A PNG keeps its own through the
    /// copy, and a TIFF loses its time zone in it.
    @Test(.tags(.conversion), arguments: [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier])
    func aResolutionIsCopiedOnlyIntoAJPEGOrHEIC(identifier: String) throws {
        let copies = ImageFormatConverter.resolutionCopyTypeIdentifiers.contains(identifier)
        #expect(try route(identifier, sourceType: identifier, quality: 1) == .copy)

        for metadata in [ImageMetadataCopyScheme.copyAll, .copyAllExceptLocation] {
            for hasOverlay in [false, true] {
                let route = try route(identifier, setsResolution: true, metadata: metadata, sourceType: identifier, quality: 1, hasOverlay: hasOverlay)
                #expect((route == .copy) == copies, "\(metadata) \(hasOverlay)")
            }
        }

        #expect(try route(identifier, setsResolution: true, metadata: .stripAll, sourceType: identifier, quality: 1) != .copy)
        #expect(try route(identifier, resizes: true, setsResolution: true, sourceType: identifier, quality: 1) != .copy)
    }

    /// Kept in its own type, a file taking only a resolution is copied whatever the quality, which encodes nothing.
    @Test(.tags(.conversion), arguments: [UTType.jpeg.identifier, UTType.heic.identifier])
    func aResolutionInTheInputsOwnTypeIgnoresQuality(identifier: String) throws {
        #expect(try route(identifier, setsResolution: true, sourceType: identifier, quality: 0.5) != .copy)
        #expect(try route(identifier, setsResolution: true, keepsInputType: true, sourceType: identifier, quality: 0.5) == .copy)
        #expect(try route(identifier, keepsInputType: true, sourceType: identifier, quality: 0.5) != .copy)
        #expect(try route(identifier, setsResolution: true, keepsInputType: true, metadata: .stripAll, sourceType: identifier, quality: 0.5) != .copy)
    }

    /// A resolution changes the route only where the transcode would not keep it: stripped into JPEG.
    @Test(.tags(.conversion), arguments: ImageMetadataCopyScheme.allCases)
    func aResolutionAloneRendersOnlyStrippedIntoJPEG(metadata: ImageMetadataCopyScheme) throws {
        for type in ImageFormatConverter.imageIOOutputTypes {
            for orientation in [1, 6] {
                for resizes in [false, true] {
                    let without = try route(type.identifier, orientation: orientation, resizes: resizes, metadata: metadata)
                    let with = try route(type.identifier, orientation: orientation, resizes: resizes, setsResolution: true, metadata: metadata)
                    let rendersForIt = metadata == .stripAll && type.identifier == UTType.jpeg.identifier && without == .transcode

                    #expect(with == (rendersForIt ? .render : without), "\(type.identifier) \(orientation) \(resizes)")
                }
            }
        }
    }

    /// Only HEIC's metadata is rewritten in place without losing another field, and nothing strips in place.
    @Test(.tags(.conversion)) func aCopyChangingMetadataIsHEICOnly() throws {
        let heic = UTType.heic.identifier

        #expect(try route(heic, metadata: .copyAllExceptLocation, sourceType: heic, quality: 1) == .copy)
        #expect(try route(heic, sourceType: heic, quality: 1, hasOverlay: true) == .copy)
        #expect(try route(heic, metadata: .stripAll, sourceType: heic, quality: 1) == .transcode)

        for identifier in [UTType.jpeg.identifier, UTType.png.identifier, UTType.tiff.identifier] {
            #expect(try route(identifier, metadata: .copyAllExceptLocation, sourceType: identifier, quality: 1) != .copy)
            #expect(try route(identifier, sourceType: identifier, quality: 1, hasOverlay: true) != .copy)
            #expect(try route(identifier, metadata: .stripAll, sourceType: identifier, quality: 1) != .copy)
        }
    }

    // MARK: - Route

    @Test(arguments: [UTType.jpeg.identifier, UTType.png.identifier, UTType.tiff.identifier])
    func aResizeIntoJPEGPNGOrTIFFRenders(identifier: String) throws {
        #expect(try route(identifier, resizes: true) == .render)
    }

    /// Every path but the render writes the source's own pixels.
    @Test(arguments: [UTType.jpeg.identifier, UTType.heic.identifier, UTType.tiff.identifier, UTType.png.identifier])
    func anAdjustedFileRenders(identifier: String) throws {
        for metadata in ImageMetadataCopyScheme.allCases {
            #expect(try route(identifier, adjusts: true, metadata: metadata) == .render)
        }
    }

    @Test func aResizeIntoHEICTranscodes() throws {
        #expect(try route(UTType.heic.identifier, resizes: true) == .transcode)
    }

    /// ImageIO's resize takes only a long edge and can miss the short side by a pixel.
    @Test(.tags(.conversion), arguments: [ImageSizeLimit.shortEdge(pixels: 1080), .fit(width: 1920, height: 1080), .fit(width: nil, height: 1080)])
    func aResizeIntoHEICBoundByAnExactSideRenders(limit: ImageSizeLimit) throws {
        #expect(try route(UTType.heic.identifier, resizes: true, resizeTranscodes: limit.transcodesExactly) == .render)
    }

    @Test(.tags(.conversion), arguments: [ImageSizeLimit.longEdge(pixels: 2048), .percent(50)])
    func aResizeIntoHEICByLongEdgeOrPercentTranscodes(limit: ImageSizeLimit) throws {
        #expect(try route(UTType.heic.identifier, resizes: true, resizeTranscodes: limit.transcodesExactly) == .transcode)
    }

    /// AVIF drops the orientation tag and refuses the metadata rewrite, so no scheme transcodes it.
    @Test(arguments: ImageMetadataCopyScheme.allCases)
    func anAVIFAlwaysRenders(metadata: ImageMetadataCopyScheme) throws {
        #expect(try route("public.avif", metadata: metadata) == .render)
    }

    /// GIF refuses the rewrite that restores what a transcode drops, so only a strip transcodes it.
    @Test func aGIFRendersUnlessItsMetadataIsStripped() throws {
        #expect(try route(UTType.gif.identifier, metadata: .copyAll) == .render)
        #expect(try route(UTType.gif.identifier, metadata: .copyAllExceptLocation) == .render)
        #expect(try route(UTType.gif.identifier, metadata: .stripAll) == .transcode)
    }

    /// A TIFF metadata rewrite loses the EXIF time zone offsets, so a TIFF keeping metadata is written from the decode.
    @Test func aTIFFKeepingMetadataIsRewrapped() throws {
        #expect(try route(UTType.tiff.identifier, metadata: .copyAll) == .rewrap)
        #expect(try route(UTType.tiff.identifier, metadata: .copyAllExceptLocation) == .rewrap)
        #expect(try route(UTType.tiff.identifier, metadata: .stripAll) == .transcode)
        #expect(try route(UTType.tiff.identifier, resizes: true) == .render)
    }

    @Test func aRotatedSourceIntoGIFRendersEvenWhenStripped() throws {
        #expect(try route(UTType.gif.identifier, orientation: 6, metadata: .stripAll) == .render)
    }

    @Test(arguments: [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier])
    func aRotatedSourceIntoATaggedFormatTranscodes(identifier: String) throws {
        #expect(try route(identifier, orientation: 6) == .transcode)
    }

    @Test func aCMYKSourceRenders() throws {
        #expect(try route(UTType.jpeg.identifier, colorModel: kCGImagePropertyColorModelCMYK as String) == .render)
    }

    // MARK: - Sizes

    @Test(arguments: 1 ... 8)
    func theRotatingOrientationsSwapTheDisplayedSize(orientation: Int) {
        let size = ImageFormatConverter.displayedSize(width: 4, height: 3, orientation: orientation)
        let rotates = orientation >= 5

        #expect(size == .init(width: rotates ? 3 : 4, height: rotates ? 4 : 3))
    }

    @Test func aLimitScalesTheLongestEdgeAndNeverEnlarges() {
        #expect(ImageFormatConverter.limitedSize(.init(width: 1600, height: 900), maxPixelSize: 800) == .init(width: 800, height: 450))
        #expect(ImageFormatConverter.limitedSize(.init(width: 900, height: 1600), maxPixelSize: 800) == .init(width: 450, height: 800))
        #expect(ImageFormatConverter.limitedSize(.init(width: 1600, height: 900), maxPixelSize: 1600) == nil)
        #expect(ImageFormatConverter.limitedSize(.init(width: 1600, height: 900), maxPixelSize: nil) == nil)
    }

    // MARK: - Offered types

    @Test func theOfferedTypesIncludeThePhotoFormatsAndNoDocumentsTexturesOrIcons() {
        let identifiers = ImageConversionFormats().outputTypes.map(\.identifier)

        for required in [UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier, "public.avif"] {
            #expect(identifiers.contains(required), "\(required) is not offered")
        }

        for excluded in ["com.adobe.pdf", "com.microsoft.dds", "org.khronos.astc", "public.pvr", "com.apple.icns", "com.microsoft.ico"] {
            #expect(!identifiers.contains(excluded), "\(excluded) is offered")
        }
    }

    @Test func typesThatKeepMetadataAreOfferedFirst() {
        let formats = ImageConversionFormats()
        let keeps = formats.outputTypes.map(formats.carriesMetadata)

        #expect(keeps == keeps.sorted { $0 && !$1 })
    }

    // MARK: - Options

    @Test func optionsDecodeFromAnEmptyObjectToTheDefaults() throws {
        let decoded = try JSONDecoder().decode(ImageConversionOptions.self, from: Data("{}".utf8))

        #expect(decoded == ImageConversionOptions())
    }

    @Test(.tags(.conversion)) func optionsSavedBeforeTheColorProfileKeepTheOriginal() throws {
        let decoded = try JSONDecoder().decode(ImageConversionOptions.self, from: Data(#"{"format":"public.png","quality":0.5}"#.utf8))

        #expect(decoded.colorProfile == .keep)
        #expect(decoded.format == UTType.png.identifier)
    }

    @Test(.tags(.conversion), arguments: ImageColorProfile.allCases)
    func eachColorProfileRoundTrips(profile: ImageColorProfile) throws {
        let options = ImageConversionOptions(colorProfile: profile)
        let decoded = try JSONDecoder().decode(ImageConversionOptions.self, from: JSONEncoder().encode(options))

        #expect(decoded.colorProfile == profile)
    }

    @Test func optionsRoundTripThroughJSON() throws {
        let options = ImageConversionOptions(
            format: UTType.png.identifier, quality: 0.4, sizeLimit: .longEdge(pixels: 2048), conflictScheme: .unique, metadata: .copyAllExceptLocation
        )
        let decoded = try JSONDecoder().decode(ImageConversionOptions.self, from: JSONEncoder().encode(options))

        #expect(decoded == options)
    }

    @Test func qualityIsClampedAndANonFiniteValueFallsBackToTheDefault() {
        #expect(ImageConversionOptions(quality: 2).quality == 1)
        #expect(ImageConversionOptions(quality: -1).quality == 0)
        #expect(ImageConversionOptions(quality: .nan).quality == ImageAdjustmentRenderer.defaultFileQuality)

        var options = ImageConversionOptions()
        options.quality = 5
        #expect(options.quality == 1)
    }

    // MARK: - RAW decoder version

    /// Neither a transcode nor a rewrap develops, so a pinned version needs the render.
    @Test func aPinnedRAWDecoderVersionAloneRendersEdits() {
        let input = URL(fileURLWithPath: "/in.dng")
        let output = URL(fileURLWithPath: "/out.heic")
        let options = ImageConversionOptions(format: UTType.heic.identifier)

        #expect(!ImageConversionSource(input: input, output: output, options: options).rendersEdits)
        #expect(ImageConversionSource(input: input, output: output, options: options, rawDecoderVersion: "8").rendersEdits)
    }
}
