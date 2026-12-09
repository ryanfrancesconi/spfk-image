// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import Testing

@testable import SPFKImage

/// Each size mode's target for a landscape and a portrait photo, the no-enlarge rule, sanitizing and coding.
@Suite(.tags(.conversion))
struct ImageSizeLimitTests {
    private func size(_ limit: ImageSizeLimit, _ width: Int, _ height: Int) -> [Int]? {
        limit.limitedSize(width: width, height: height).map { [$0.width, $0.height] }
    }

    @Test func longEdgeScalesTheLongestSide() {
        #expect(size(.longEdge(pixels: 2048), 4032, 3024) == [2048, 1536])
        #expect(size(.longEdge(pixels: 2048), 3024, 4032) == [1536, 2048])
    }

    @Test func shortEdgeSetsTheShortestSideExactly() {
        #expect(size(.shortEdge(pixels: 1080), 4032, 3024) == [1440, 1080])
        #expect(size(.shortEdge(pixels: 1080), 3024, 4032) == [1080, 1440])
        #expect(size(.shortEdge(pixels: 1000), 1703, 2016) == [1000, 1184])
    }

    /// The box is taken as given: a portrait photo is bound by the box's height.
    @Test func fitBindsTheTighterSideExactly() {
        #expect(size(.fit(width: 1920, height: 1080), 4032, 3024) == [1440, 1080])
        #expect(size(.fit(width: 1920, height: 1080), 3024, 4032) == [810, 1080])
        #expect(size(.fit(width: 1080, height: 1920), 3024, 4032) == [1080, 1440])
    }

    @Test func fitWithOneSideBlankBindsThatSideAlone() {
        #expect(size(.fit(width: 1920, height: nil), 4032, 3024) == [1920, 1440])
        #expect(size(.fit(width: 1920, height: nil), 3024, 4032) == [1920, 2560])
        #expect(size(.fit(width: nil, height: 1080), 4032, 3024) == [1440, 1080])
    }

    @Test func percentScalesBothSides() {
        #expect(size(.percent(50), 4032, 3024) == [2016, 1512])
        #expect(size(.percent(33), 1703, 2016) == [562, 665])
    }

    @Test(arguments: [
        ImageSizeLimit.longEdge(pixels: 4032), .shortEdge(pixels: 3024), .fit(width: 4032, height: nil),
        .fit(width: nil, height: 5000), .fit(width: 5000, height: 3024), .percent(99.99),
    ])
    func noModeEnlargesOrRewritesTheSameSize(limit: ImageSizeLimit) {
        #expect(limit.limitedSize(width: 4032, height: 3024) == nil)
        #expect(limit.limitedSize(width: 400, height: 300) == nil)
    }

    @Test func aTinyImageAtAPercentIsKept() {
        #expect(size(.percent(50), 1, 1) == nil)
    }

    @Test func sanitizingRejectsLimitsThatMeanNothing() {
        #expect(ImageSizeLimit.sanitized(.longEdge(pixels: 0)) == nil)
        #expect(ImageSizeLimit.sanitized(.shortEdge(pixels: -1)) == nil)
        #expect(ImageSizeLimit.sanitized(.fit(width: nil, height: nil)) == nil)
        #expect(ImageSizeLimit.sanitized(.fit(width: 0, height: -3)) == nil)
        #expect(ImageSizeLimit.sanitized(.fit(width: 0, height: 1080)) == .fit(width: nil, height: 1080))
        #expect(ImageSizeLimit.sanitized(.percent(0)) == nil)
        #expect(ImageSizeLimit.sanitized(.percent(100)) == nil)
        #expect(ImageSizeLimit.sanitized(.percent(.nan)) == nil)
        #expect(ImageSizeLimit.sanitized(.percent(25)) == .percent(25))
        #expect(ImageSizeLimit.sanitized(nil) == nil)
    }

    @Test func optionsSanitizeTheLimit() {
        #expect(ImageConversionOptions(sizeLimit: .longEdge(pixels: 0)).sizeLimit == nil)

        var options = ImageConversionOptions(sizeLimit: .longEdge(pixels: 100))
        options.sizeLimit = .percent(150)
        #expect(options.sizeLimit == nil)
    }

    @Test func anOldMaxPixelSizeDecodesAsALongEdge() throws {
        let decoded = try JSONDecoder().decode(ImageConversionOptions.self, from: Data(#"{"maxPixelSize":2048}"#.utf8))
        #expect(decoded.sizeLimit == .longEdge(pixels: 2048))

        let zero = try JSONDecoder().decode(ImageConversionOptions.self, from: Data(#"{"maxPixelSize":0}"#.utf8))
        #expect(zero.sizeLimit == nil)
    }

    @Test(arguments: [
        ImageSizeLimit.longEdge(pixels: 2048), .shortEdge(pixels: 1080), .fit(width: 1920, height: 1080),
        .fit(width: nil, height: 1080), .fit(width: 1920, height: nil), .percent(50),
    ])
    func eachLimitRoundTripsThroughTheOptions(limit: ImageSizeLimit) throws {
        let options = ImageConversionOptions(sizeLimit: limit)
        let data = try JSONEncoder().encode(options)
        let decoded = try JSONDecoder().decode(ImageConversionOptions.self, from: data)

        #expect(decoded.sizeLimit == limit)
        #expect(String(decoding: data, as: UTF8.self).contains("maxPixelSize") == false)
    }

    @Test func onlyTheLongEdgeAndPercentTranscodeExactly() {
        #expect(ImageSizeLimit.longEdge(pixels: 1).transcodesExactly)
        #expect(ImageSizeLimit.percent(50).transcodesExactly)
        #expect(!ImageSizeLimit.shortEdge(pixels: 1).transcodesExactly)
        #expect(!ImageSizeLimit.fit(width: 1, height: nil).transcodesExactly)
    }
}
