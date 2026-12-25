// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// A RAW file Core Image opens but cannot develop, drawn from the preview the camera embedded in it.
/// `_ZR10268.NEF` is a Nikon ZR High Efficiency* file; `DSCF4449.RAF` develops.
@Suite(.tags(.file, .rawDevelop), .serialized, .enabled(if: RAWSamples.folder != nil))
final class RAWNoDecoderTests: BinTestCase {
    private static let undecodable = "_ZR10268.NEF"
    private static let decodable = "DSCF4449.RAF"

    private func sample(_ name: String) throws -> URL {
        try #require(RAWSamples.url(name), "\(name) is not in the samples folder")
    }

    /// A RAW decode blocks its thread, so it runs in a `BlockingCallLimiter` slot.
    private func make(_ url: URL, maxPixelSize: Int, allowsEmbeddedThumbnail: Bool) async -> CGImage? {
        await BlockingCallLimiter.shared.run {
            StillImageThumbnail.make(url: url, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: allowsEmbeddedThumbnail)
        }
    }

    private func longEdge(_ image: CGImage) -> Int {
        max(image.width, image.height)
    }

    /// The image drawn into 8-bit sRGB at a fixed small size, for comparing two renders of one picture.
    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let width = 64, height = 64
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))

        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        return bytes
    }

    @Test func hasDecoderTellsTheCamerasApart() throws {
        #expect(!RAWDevelop.hasDecoder(contentsOf: try sample(Self.undecodable)))
        #expect(RAWDevelop.hasDecoder(contentsOf: try sample(Self.decodable)))
    }

    @Test func aFileWithNoDecoderOffersNoDecoderVersionAndNoSession() throws {
        let url = try sample(Self.undecodable)

        #expect(RAWDevelop.decoderVersions(contentsOf: url) == nil)
        #expect(throws: RAWDevelopError.noDecoder) { try RAWDevelop.Session(contentsOf: url) }
    }

    @Test func aDisplayDecodeFallsBackToTheEmbeddedPreview() async throws {
        let url = try sample(Self.undecodable)
        let image = try #require(await make(url, maxPixelSize: 4000, allowsEmbeddedThumbnail: false))

        #expect(longEdge(image) == 4000)
    }

    /// The camera's own thumbnail is 4:3, letterboxing the 3:2 picture; ImageIO answers with it at
    /// 160 px and below.
    @Test(arguments: [false, true])
    func aSmallDecodeIsThePictureNotTheLetterboxedThumbnail(allowsEmbeddedThumbnail: Bool) async throws {
        let url = try sample(Self.undecodable)
        let image = try #require(await make(url, maxPixelSize: 128, allowsEmbeddedThumbnail: allowsEmbeddedThumbnail))

        #expect(image.width == 128 && image.height == 85)
    }

    @Test func aSmallDevelopIsThePictureNotTheLetterboxedThumbnail() async throws {
        let url = try sample(Self.undecodable)
        let recipe = StillThumbnailRecipe(
            adjustments: ImageAdjustmentDescription(light: .init(exposure: 1)), decoderVersion: nil, fingerprint: "small"
        )
        let developed = try await StillImageThumbnail.developed(url: url, maxPixelSize: 128, recipe: recipe)

        #expect(developed.width == 128 && developed.height == 85)
    }

    @Test func aDecodableRAWsSmallThumbnailKeepsItsSize() async throws {
        let url = try sample(Self.decodable)
        let image = try #require(await make(url, maxPixelSize: 128, allowsEmbeddedThumbnail: true))

        #expect(image.width == 128 && image.height == 85)
    }

    @Test func aDecodableRAWStillDecodesAboveItsEmbeddedPreview() async throws {
        let url = try sample(Self.decodable)
        let image = try #require(await make(url, maxPixelSize: 4000, allowsEmbeddedThumbnail: false))

        // Its largest embedded preview is 1920 px wide.
        #expect(longEdge(image) == 4000)
    }

    @Test func aDevelopRendersTheAdjustmentsOnThePreview() async throws {
        let url = try sample(Self.undecodable)
        let recipe = StillThumbnailRecipe(
            adjustments: ImageAdjustmentDescription(light: .init(exposure: 1.5)), decoderVersion: nil, fingerprint: "brighter"
        )

        let developed = try await StillImageThumbnail.developed(url: url, maxPixelSize: 1000, recipe: recipe)
        let plain = try #require(await make(url, maxPixelSize: 1000, allowsEmbeddedThumbnail: false))

        #expect(longEdge(developed) == 1000)
        #expect(developed.width == plain.width && developed.height == plain.height)
        #expect(try pixels(developed) != pixels(plain))
    }

    @Test func theSourceSizeIsThePreviewSize() throws {
        #expect(StillImageThumbnail.sourceSize(of: try sample(Self.undecodable)) == CGSize(width: 6048, height: 4032))
    }

    @Test func theDisplayedSizeIsThePreviewSize() throws {
        let url = try sample(Self.undecodable)
        let plain = try #require(ImageAdjustmentRenderer.displayedPixelSize(contentsOf: url))
        let turned = try #require(ImageAdjustmentRenderer.displayedPixelSize(contentsOf: url, fileOrientation: .right))

        #expect(plain.width == 6048 && plain.height == 4032)
        #expect(turned.width == 4032 && turned.height == 6048)
    }

    @Test func theFailureDescriptionSaysThereIsNoDecoder() throws {
        #expect(StillImageThumbnail.failureDescription(url: try sample(Self.undecodable)).contains("no RAW decoder for this camera"))
        #expect(!StillImageThumbnail.failureDescription(url: try sample(Self.decodable)).contains("no RAW decoder"))
    }

    @Test(arguments: [false, true])
    func itConvertsToJPEGFromThePreview(adjusted: Bool) async throws {
        let source = ImageConversionSource(
            input: try sample(Self.undecodable),
            output: bin.appendingPathComponent("zr-\(adjusted)").appendingPathExtension("jpg"),
            options: ImageConversionOptions(format: UTType.jpeg.identifier),
            adjustments: adjusted ? ImageAdjustmentDescription(light: .init(exposure: -1)) : nil
        )

        let output = try await ImageFormatConverter(source: source).convert().output
        let written = try #require(StillImageThumbnail.sourceSize(of: output))

        #expect(written == CGSize(width: 6048, height: 4032))
    }
}
