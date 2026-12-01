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

    @Test func largerOfTwoChromaticColorsWins() throws {
        let result = try #require(DominantColor(try striped([(blue, 6), (red, 14)])))

        expectClose(result.color, red)
        #expect(abs(result.share - 0.7) < 1e-9)
    }

    @Test func chromaticColorWinsOverALargerNeutral() throws {
        #expect(0.2 >= DominantColor.minimumChromaticShare)
        let result = try #require(DominantColor(try striped([(white, 16), (red, 4)])))

        expectClose(result.color, red)
    }

    @Test func neutralWinsWhenChromaticShareIsSmall() throws {
        #expect(0.05 < DominantColor.minimumChromaticShare)
        let result = try #require(DominantColor(try striped([(white, 19), (red, 1)])))

        expectClose(result.color, white)
        #expect(result.clusters.count == 2)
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
