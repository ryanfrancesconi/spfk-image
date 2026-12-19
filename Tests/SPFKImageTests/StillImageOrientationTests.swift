// Copyright Ryan Francesconi. All Rights Reserved.

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import SPFKVisualBase
import Testing

@testable import SPFKImage

/// Decodes told the file displays with an orientation other than its own tag, against real RAW files
/// named by `SPFK_RAW_SAMPLES`: `DSCF3303.RAF` is tagged 1, `X100VI-tag8.RAF` is tagged 8.
@Suite(.tags(.file, .rawDevelop), .serialized, .enabled(if: RAWSamples.folder != nil))
final class StillImageOrientationTests: BinTestCase {
    private static let edge = 256

    private func make(_ url: URL, embedded: Bool = false, _ fileOrientation: OrientationEdit? = nil) async throws -> CGImage {
        try await BlockingCallLimiter.shared.run {
            try #require(StillImageThumbnail.make(
                url: url, maxPixelSize: Self.edge, allowsEmbeddedThumbnail: embedded, fileOrientation: fileOrientation
            ))
        }
    }

    /// Each image drawn into 8-bit sRGB; nil unless the two are the same size.
    private func meanDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height, let left = rgba(a), let right = rgba(b) else { return nil }
        let total = zip(left, right).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(left.count)
    }

    private func rgba(_ image: CGImage) -> [UInt8]? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }

        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }

        let bytes = UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: image.width * image.height * 4), count: image.width * image.height * 4)
        return bytes.enumerated().filter { $0.offset % 4 != 3 }.map(\.element)
    }

    private func bytes(_ image: CGImage) -> Data? {
        image.dataProvider?.data as Data?
    }

    // MARK: - Thumbnails

    @Test(arguments: [false, true])
    func noFileOrientationIsImageIOsOwnTransform(embedded: Bool) async throws {
        for name in ["DSCF3303.RAF", "X100VI-tag8.RAF"] {
            let url = try sample(name)
            let made = try await make(url, embedded: embedded)

            let direct = try #require(await BlockingCallLimiter.shared.run { () -> CGImage? in
                let options: [CFString: Any] = [
                    embedded ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: Self.edge,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            })

            #expect(made.width == direct.width && made.height == direct.height, "\(name)")
            #expect(made.bitmapInfo == direct.bitmapInfo, "\(name)")
            #expect(bytes(made) == bytes(direct), "\(name)")
        }
    }

    /// ImageIO turns its thumbnail by redrawing it, which softens it; the override's turn moves pixels
    /// exactly, so the two differ by that blur (measured 1.3/255), against 58-70/255 for a wrong turn.
    @Test func theFilesOwnTagAsAnOverrideMatchesImageIO() async throws {
        let url = try sample("X100VI-tag8.RAF")
        let stored = try storedSize(url)
        try #require(stored.tag == 8)

        let transformed = try await make(url)
        let overridden = try await make(url, OrientationEdit(rawValue: stored.tag))

        let difference = try #require(meanDifference(transformed, overridden))
        print("X100VI-tag8 thumbnail, tag 8 override against ImageIO's transform: mean difference \(difference)/255")

        #expect(difference <= 2)

        for wrong in [OrientationEdit.leftMirrored, .right, .rightMirrored] {
            let other = try await make(url, wrong)
            #expect(try #require(meanDifference(transformed, other)) > 10 * difference, "\(wrong)")
        }
    }

    @Test func anOverrideTurnsAThumbnailTheFileDoesNot() async throws {
        let url = try sample("DSCF3303.RAF")
        try #require(try storedSize(url).tag == 1)

        let plain = try await make(url)
        let turned = try await make(url, .right)

        #expect(turned.width == plain.height)
        #expect(turned.height == plain.width)

        let expected = try #require(
            CIContext().createCGImage(
                OrientationEdit.right.apply(to: CIImage(cgImage: plain)),
                from: CGRect(x: 0, y: 0, width: plain.height, height: plain.width)
            )
        )
        let difference = try #require(meanDifference(turned, expected))
        print("DSCF3303 thumbnail, override 6 against the plain decode turned: mean difference \(difference)/255")

        #expect(difference <= 0.5)
    }

    @Test func upOverridesTheTagWithTheStoredPixels() async throws {
        let url = try sample("X100VI-tag8.RAF")
        let stored = try storedSize(url)

        let image = try await make(url, .up)

        #expect((image.width > image.height) == (stored.width > stored.height))
    }

    @Test func theAdmittedDecodeTakesTheOverride() async throws {
        let url = try sample("DSCF3303.RAF")

        let made = try await make(url, .right)
        let admitted = try #require(await StillImageThumbnail.admitted(
            url: url, maxPixelSize: Self.edge, allowsEmbeddedThumbnail: false, fileOrientation: .right
        ))

        #expect(bytes(admitted) == bytes(made))
    }

    // MARK: - Develop

    @Test func aDevelopTakesAnAbsoluteOrientation() async throws {
        try await BlockingCallLimiter.shared.run {
            let tag1 = try sample("DSCF3303.RAF")
            let stored1 = try storedSize(tag1)
            let right = try RAWDevelop.develop(contentsOf: tag1, options: .init(orientation: .right)).image.extent
            #expect(Int(right.width) == stored1.height)
            #expect(Int(right.height) == stored1.width)

            let tag8 = try sample("X100VI-tag8.RAF")
            let stored8 = try storedSize(tag8)
            let up = try RAWDevelop.develop(contentsOf: tag8, options: .init(orientation: .up)).image.extent
            #expect(Int(up.width) == stored8.width)
            #expect(Int(up.height) == stored8.height)
        }
    }

    @Test func noDevelopOrientationIsTheFilesOwnTag() async throws {
        let url = try sample("X100VI-tag8.RAF")
        let tag = try #require(OrientationEdit(rawValue: storedSize(url).tag))
        let recipe = StillThumbnailRecipe(adjustments: ImageAdjustmentDescription(), decoderVersion: nil, fingerprint: "test")

        let plain = try await StillImageThumbnail.developed(url: url, maxPixelSize: Self.edge, recipe: recipe)
        let explicit = try await StillImageThumbnail.developed(url: url, maxPixelSize: Self.edge, recipe: recipe, fileOrientation: tag)

        #expect(plain.width < plain.height)
        #expect(bytes(plain) == bytes(explicit))
    }

    @Test func aDevelopedThumbnailTakesTheOverride() async throws {
        let url = try sample("DSCF3303.RAF")
        let recipe = StillThumbnailRecipe(adjustments: ImageAdjustmentDescription(), decoderVersion: nil, fingerprint: "test")

        let plain = try await StillImageThumbnail.developed(url: url, maxPixelSize: Self.edge, recipe: recipe)
        let turned = try await StillImageThumbnail.developed(url: url, maxPixelSize: Self.edge, recipe: recipe, fileOrientation: .right)

        #expect(turned.width == plain.height)
        #expect(turned.height == plain.width)
    }

    // MARK: - Analysis

    @Test func theDisplayedSizeTakesTheOverride() throws {
        let url = try sample("DSCF3303.RAF")
        let stored = try storedSize(url)

        let plain = try #require(ImageAdjustmentRenderer.displayedPixelSize(contentsOf: url))
        let turned = try #require(ImageAdjustmentRenderer.displayedPixelSize(contentsOf: url, fileOrientation: .right))
        let tag8 = try #require(ImageAdjustmentRenderer.displayedPixelSize(contentsOf: try sample("X100VI-tag8.RAF"), fileOrientation: .up))
        let stored8 = try storedSize(try sample("X100VI-tag8.RAF"))

        #expect(plain.width == stored.width && plain.height == stored.height)
        #expect(turned.width == stored.height && turned.height == stored.width)
        #expect(tag8.width == stored8.width && tag8.height == stored8.height)
    }
}

// File scope, so an admitted body can call them without capturing the suite.
private func sample(_ name: String) throws -> URL {
    try #require(RAWSamples.url(name), "\(name) is not in the samples folder")
}

private func properties(_ url: URL) throws -> [String: Any] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any])
}

private func storedSize(_ url: URL) throws -> (width: Int, height: Int, tag: Int) {
    let properties = try properties(url)
    return try (
        #require(properties[kCGImagePropertyPixelWidth as String] as? Int),
        #require(properties[kCGImagePropertyPixelHeight as String] as? Int),
        properties[kCGImagePropertyOrientation as String] as? Int ?? 1
    )
}
