// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import CoreImage
import Foundation
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKImage

struct DominantColorTests {
    /// A picture `width` pixels wide whose columns are filled left to right by `bands`, each a color
    /// and a column count. Small enough that the analysis draws it at its own size.
    private func striped(_ bands: [(color: HexColor, columns: Int)], height: Int = 20) throws -> CGImage {
        let width = bands.reduce(0) { $0 + $1.columns }
        let context = try #require(Self.context(width: width, height: height))
        var x = 0

        for band in bands {
            context.setFillColor(band.color.cgColor)
            context.fill(CGRect(x: x, y: 0, width: band.columns, height: height))
            x += band.columns
        }

        return try #require(context.makeImage())
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.clear(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private func expectClose(_ a: HexColor, _ b: HexColor, within tolerance: CGFloat = 1.0 / 255, _ comment: Comment? = nil) {
        #expect(abs(a.red - b.red) <= tolerance + 1e-9, comment)
        #expect(abs(a.green - b.green) <= tolerance + 1e-9, comment)
        #expect(abs(a.blue - b.blue) <= tolerance + 1e-9, comment)
    }

    let red = HexColor(red: 0.85, green: 0.1, blue: 0.1)
    let blue = HexColor(red: 0.1, green: 0.2, blue: 0.85)
    let white = HexColor(red: 1, green: 1, blue: 1)

    // MARK: - Analysis

    @Test func solidColorReturnsItself() throws {
        let color = HexColor(red: 0.8, green: 0.3, blue: 0.1)
        let result = try #require(DominantColor(try striped([(color, 30)])))

        expectClose(result.color, color)
        #expect(result.share == 1)
        #expect(result.clusters.count == 1)
        #expect(result.color.alpha == 1)
    }

    @Test func largerOfTwoSimilarColorsWins() throws {
        let result = try #require(DominantColor(try striped([(blue, 6), (red, 14)])))

        expectClose(result.color, red)
        #expect(abs(result.share - 0.7) < 1e-9)
    }

    @Test func aColorWinsOverALargerWhite() throws {
        let result = try #require(DominantColor(try striped([(white, 16), (red, 4)])))

        expectClose(result.color, red)
    }

    @Test func aSpeckBelowTheShareFloorLoses() throws {
        let context = try #require(Self.context(width: 20, height: 20))
        context.setFillColor(white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        context.setFillColor(red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let image = try #require(context.makeImage())

        let share = 1.0 / 400
        let redChroma = DominantColor.chroma(DominantColor.oklab(red))
        #expect(share < DominantColor.requiredShare(color: redChroma - DominantColor.grayChroma, parameters: .default))

        let result = try #require(DominantColor(image))
        expectClose(result.color, white)
    }

    /// A cyclist's yellow jacket in a gray-brown tunnel: one vivid cluster at 5% beats the neutrals.
    @Test func aSmallVividSubjectWinsOverNeutrals() throws {
        let yellow = try #require(HexColor(string: "D5A536"))
        let bands: [(color: HexColor, columns: Int)] = try [
            ("7C6B60", 11), ("978B84", 10), ("514942", 9), ("292220", 6), ("C1BFBE", 2),
        ].map { (try #require(HexColor(string: $0.0)), $0.1) } + [(yellow, 2)]

        let result = try #require(DominantColor(try striped(bands)))
        expectClose(result.color, yellow)
    }

    /// A rider's red jersey on a forest trail: a vivid 1% beats muted gray-greens.
    @Test func aOnePercentVividSubjectWinsOverMutedNeutrals() throws {
        let red = try #require(HexColor(string: "BC2C24"))
        let neutrals = try ["999B89", "777B6D", "51574A", "BDBDB0", "2F312B"].map { try #require(HexColor(string: $0)) }
        let context = try #require(Self.context(width: 20, height: 20))
        for (index, color) in neutrals.enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: index * 4, y: 0, width: 4, height: 20))
        }
        context.setFillColor(red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try #require(context.makeImage())

        let result = try #require(DominantColor(image))
        expectClose(result.color, red)
    }

    /// The same trail without the rider comes out as its lightest muted green, not gray.
    @Test func aMutedPictureReturnsItsMostColorfulLightArea() throws {
        let bands: [(color: HexColor, columns: Int)] = try [("999B89", 6), ("777B6D", 5), ("51574A", 4), ("BDBDB0", 3), ("2F312B", 2)]
            .map { (try #require(HexColor(string: $0.0)), $0.1) }

        let result = try #require(DominantColor(try striped(bands)))
        expectClose(result.color, bands[0].color)
    }

    @Test func aSnowfieldWithBluishShadowIsWhite() throws {
        let snow = HexColor(red: 0.97, green: 0.97, blue: 0.98)
        let shadow = try #require(HexColor(string: "B4BCCB"))
        #expect(DominantColor.chroma(DominantColor.oklab(shadow)) > DominantColor.chroma(DominantColor.oklab(snow)))

        let result = try #require(DominantColor(try striped([(snow, 15), (shadow, 5)])))
        expectClose(result.color, snow)
    }

    @Test func anAllWhitePictureIsWhite() throws {
        let result = try #require(DominantColor(try striped([(white, 20)])))
        expectClose(result.color, white)
    }

    /// A night scene: a near-black field with a few small dim lights stays black.
    @Test func aNightFieldWithSmallDimLightsIsBlack() throws {
        let night = HexColor(red: 0.03, green: 0.03, blue: 0.04)
        let light = HexColor(red: 0.55, green: 0.5, blue: 0.35)
        let context = try #require(Self.context(width: 20, height: 20))
        context.setFillColor(night.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        context.setFillColor(light.cgColor)
        for x in [3, 9, 15] { context.fill(CGRect(x: x, y: 10, width: 1, height: 2)) }
        let image = try #require(context.makeImage())

        let result = try #require(DominantColor(image))
        expectClose(result.color, night)
    }

    /// A subject the clustering splits into two near-identical yellows is judged on their combined
    /// area, so it beats a red as large as either half.
    @Test func aSplitSubjectIsJudgedWhole() throws {
        let yellow = try #require(HexColor(string: "E4B745"))
        let darkerYellow = try #require(HexColor(string: "BE8D23"))
        let red = try #require(HexColor(string: "DB2618"))
        let neutrals = try ["7C6B60", "978B84", "514942"].map { try #require(HexColor(string: $0)) }

        let context = try #require(Self.context(width: 20, height: 20))
        for (index, color) in neutrals.enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: index * 7, width: 20, height: 7))
        }
        for (row, color) in [yellow, darkerYellow, red].enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: 17 + row, width: 10, height: 1))
        }
        let image = try #require(context.makeImage())

        let result = try #require(DominantColor(image))
        expectClose(result.color, yellow)
    }

    @Test func aBrightSubjectWinsOverABlackField() throws {
        let black = HexColor(red: 0.02, green: 0.02, blue: 0.03)
        let orange = HexColor(red: 0.95, green: 0.55, blue: 0.2)
        let result = try #require(DominantColor(try striped([(black, 18), (orange, 2)])))

        expectClose(result.color, orange)
    }

    @Test func anAllBlackPictureIsBlack() throws {
        let black = HexColor(red: 0.02, green: 0.02, blue: 0.02)
        let result = try #require(DominantColor(try striped([(black, 20)])))

        expectClose(result.color, black)
    }

    @Test func aGrayPictureStaysGray() throws {
        let light = HexColor(red: 0.7, green: 0.7, blue: 0.7)
        let dark = HexColor(red: 0.4, green: 0.4, blue: 0.4)
        let result = try #require(DominantColor(try striped([(dark, 12), (light, 8)])))

        #expect(result.color.hsb.saturation < 0.02)
        #expect([light, dark].contains { abs($0.red - result.color.red) <= 1.0 / 255 })
    }

    @Test func transparentPixelsAreIgnored() throws {
        let context = try #require(Self.context(width: 200, height: 200))
        context.setFillColor(blue.cgColor)
        context.fillEllipse(in: CGRect(x: 50, y: 50, width: 100, height: 100))
        let image = try #require(context.makeImage())

        let result = try #require(DominantColor(image))
        expectClose(result.color, blue, within: 3.0 / 255)
    }

    @Test func allTransparentReturnsNil() throws {
        let context = try #require(Self.context(width: 40, height: 40))
        let image = try #require(context.makeImage())

        #expect(DominantColor(image) == nil)
    }

    @Test func aPhotoGivesTheSameResultTwice() throws {
        let image = try #require(StillImageThumbnail.make(
            url: TestBundleResources.shared.songbird, maxPixelSize: 512, allowsEmbeddedThumbnail: false
        ))

        let first = try #require(DominantColor(image))
        #expect(DominantColor(image) == first)
        #expect(first.clusters.count > 1)
        #expect(abs(first.clusters.reduce(0) { $0 + $1.share } - 1) < 1e-9)
    }

    // MARK: - Matching

    @Test func nearestRespectsTheThreshold() throws {
        let near = HexColor(red: 0.83, green: 0.12, blue: 0.1)
        let distance = DominantColor.oklabDistance(near, red)
        #expect(distance > 0)

        let match = try #require(DominantColor.nearest(to: near, in: [blue, red, white], within: distance * 2))
        #expect(match.color == red)
        #expect(abs(match.distance - distance) < 1e-12)

        #expect(DominantColor.nearest(to: near, in: [blue, red, white], within: distance / 2) == nil)
    }

    @Test func nearestPrefersTheEarlierCandidateOnATie() throws {
        // Alpha is ignored, so these two are distinct candidates at the same distance.
        let opaque = HexColor(red: 0.85, green: 0.1, blue: 0.1)
        let translucent = HexColor(red: 0.85, green: 0.1, blue: 0.1, alpha: 0.5)

        let match = try #require(DominantColor.nearest(to: red, in: [blue, translucent, opaque], within: 1))
        #expect(match.color == translucent)
        #expect(match.distance == 0)

        let reversed = try #require(DominantColor.nearest(to: red, in: [blue, opaque, translucent], within: 1))
        #expect(reversed.color == opaque)
    }

    // MARK: - Shared decode

    @Test func analysisImageIsWhatAutoAnalyzes() async throws {
        let url = TestBundleResources.shared.songbird
        var crop = CropEdit()
        crop.width = 0.5
        crop.height = 0.6
        crop.centerX = 0.4
        crop.centerY = 0.55
        let orientation = OrientationEdit.right

        let decoded = try #require(StillImageThumbnail.make(
            url: url, maxPixelSize: ImageAdjustmentRenderer.autoAnalysisSize, allowsEmbeddedThumbnail: false
        ))
        let inline = orientation.apply(to: crop.apply(to: CIImage(cgImage: decoded)))
        let shared = try #require(await ImageAdjustmentRenderer.analysisImage(contentsOf: url, orientation: orientation, cropEdit: crop))

        #expect(shared.extent == inline.extent)

        let context = CIContext()
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let inlinePixels = try #require(context.createCGImage(inline, from: inline.extent, format: .RGBA8, colorSpace: space))
        let sharedPixels = try #require(context.createCGImage(shared, from: shared.extent, format: .RGBA8, colorSpace: space))
        #expect(inlinePixels.dataProvider?.data as Data? == sharedPixels.dataProvider?.data as Data?)

        let auto = await ImageAdjustmentRenderer.autoAdjustments(contentsOf: url, orientation: orientation, cropEdit: crop)
        #expect(auto == (await ImageAutoAdjustment.adjust.analyze(shared)))
    }
}
