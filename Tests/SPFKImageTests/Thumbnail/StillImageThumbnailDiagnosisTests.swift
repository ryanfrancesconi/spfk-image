// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import Testing

@testable import SPFKImage

/// The facts a failed decode's log line carries.
@Suite(.tags(.file))
final class StillImageThumbnailDiagnosisTests: BinTestCase {
    @Test func aReadablePictureReportsItsTypeAndPixelSize() throws {
        let url = TestBundleResources.shared.sharksandwich_heic
        let size = try #require(StillImageThumbnail.sourceSize(of: url))

        let description = StillImageThumbnail.failureDescription(url: url)

        #expect(description.contains("readable"))
        #expect(description.contains("status complete"))
        #expect(description.contains("public.heic"))
        #expect(description.contains("\(Int(size.width)) x \(Int(size.height)) px"))
    }

    @Test func aDamagedFileReportsItsSizeAndNoPixelSize() throws {
        let url = bin.appendingPathComponent("damaged.jpg")
        try Data("not a picture".utf8).write(to: url)

        let description = StillImageThumbnail.failureDescription(url: url)

        #expect(description.hasPrefix("13 bytes, readable"))
        #expect(description.contains("0 images"))
        #expect(description.contains("no pixel size"))
    }
}
