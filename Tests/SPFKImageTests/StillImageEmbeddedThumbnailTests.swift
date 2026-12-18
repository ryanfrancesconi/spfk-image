// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// Reading whether a file stores a thumbnail, and that the decode answers as ImageIO did when asked
/// for one regardless. The errors ImageIO logs for an absent one are not observable from a test.
@Suite(.tags(.file))
final class StillImageEmbeddedThumbnailTests: BinTestCase {
    /// A 1200×800 HEIC, written while holding a `BlockingCallLimiter` slot: the encode may run on the
    /// software HEVC encoder, which blocks its thread.
    static func writeHEIC(named name: String, embedsThumbnail: Bool, in directory: URL) async throws -> URL {
        let url = directory.appendingPathComponent(name)
        try await BlockingCallLimiter.shared.run { try encodeHEIC(to: url, embedsThumbnail: embedsThumbnail) }
        return url
    }

    private static func encodeHEIC(to url: URL, embedsThumbnail: Bool) throws {
        let width = 1200, height = 800
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 100, y: 100, width: 400, height: 300))
        let image = try #require(context.makeImage())

        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil))
        let options: [CFString: Any] = [kCGImageDestinationEmbedThumbnail: embedsThumbnail]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
    }

    private func source(_ url: URL) throws -> CGImageSource {
        try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    }

    /// What ImageIO returned when asked for any stored thumbnail, without the pre-check.
    private func unchecked(_ url: URL, maxPixelSize: Int) throws -> CGSize {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        let image = try #require(CGImageSourceCreateThumbnailAtIndex(try source(url), 0, options as CFDictionary))
        return CGSize(width: image.width, height: image.height)
    }

    @Test(arguments: [false, true])
    func aHEICReportsWhetherItStoresAThumbnail(embedsThumbnail: Bool) async throws {
        let url = try await Self.writeHEIC(named: "embeds-\(embedsThumbnail).heic", embedsThumbnail: embedsThumbnail, in: bin)

        #expect(StillImageThumbnail.hasEmbeddedThumbnail(try source(url)) == embedsThumbnail)
    }

    @Test(arguments: [false, true])
    func aHEICDecodesToTheSizeImageIOGaveWithoutTheCheck(embedsThumbnail: Bool) async throws {
        let url = try await Self.writeHEIC(named: "decode-\(embedsThumbnail).heic", embedsThumbnail: embedsThumbnail, in: bin)

        for maxPixelSize in [128, 320, 512] {
            let image = try #require(StillImageThumbnail.make(url: url, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: true))
            #expect(CGSize(width: image.width, height: image.height) == (try unchecked(url, maxPixelSize: maxPixelSize)))
        }
    }

    @Test func aJPEGLeavesTheChoiceToImageIO() throws {
        #expect(StillImageThumbnail.hasEmbeddedThumbnail(try source(TestBundleResources.shared.songbird)) == nil)
    }

    @Test(.tags(.rawDevelop), .enabled(if: RAWSamples.folder != nil))
    func aRAWLeavesTheChoiceToImageIO() throws {
        let url = try #require(RAWSamples.url("DSCF4449.RAF"))

        #expect(StillImageThumbnail.hasEmbeddedThumbnail(try source(url)) == nil)
    }
}
