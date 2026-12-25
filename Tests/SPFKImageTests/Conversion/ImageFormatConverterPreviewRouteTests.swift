// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import Testing

@testable import SPFKImage

/// When conversion writes a RAW's embedded preview in place of a develop.
@Suite(.tags(.rawDevelop))
struct ImageFormatConverterPreviewRouteTests {
    @Test func aRAWWithNoDecoderTakesThePreview() {
        #expect(ImageFormatConverter.takesEmbeddedPreview(isRAW: true, hasDecoder: false))
    }

    @Test func aRAWThatDevelopsIsDeveloped() {
        #expect(!ImageFormatConverter.takesEmbeddedPreview(isRAW: true, hasDecoder: true))
    }

    @Test func aFileThatIsNotRAWNeverAsksForADecoder() {
        var asked = false
        let takes = ImageFormatConverter.takesEmbeddedPreview(isRAW: false, hasDecoder: {
            asked = true
            return false
        }())

        #expect(!takes)
        #expect(!asked)
    }
}
