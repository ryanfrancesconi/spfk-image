// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import ImageIO
import SPFKBase
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// When conversion develops a RAW rather than letting ImageIO decode it.
@Suite(.tags(.rawDevelop))
struct ImageFormatConverterDevelopRouteTests {
    @Test func anEditTheDevelopTakesDevelopsWithoutAskingTheFile() {
        var asked = false
        let develops = ImageFormatConverter.developsRAW(isRAW: true, takesPreview: false, needsDevelop: true, differsFromDecode: {
            asked = true
            return false
        }())

        #expect(develops)
        #expect(!asked)
    }

    @Test(arguments: [true, false])
    func anUneditedRAWDevelopsOnlyWhenItDiffersFromItsDecode(differs: Bool) {
        #expect(ImageFormatConverter.developsRAW(isRAW: true, takesPreview: false, needsDevelop: false, differsFromDecode: differs) == differs)
    }

    @Test(arguments: [(false, false), (true, true)])
    func aFileThatIsNotRAWOrTakesThePreviewNeverDevelopsOrAsks(isRAW: Bool, takesPreview: Bool) {
        var asked = false
        let develops = ImageFormatConverter.developsRAW(isRAW: isRAW, takesPreview: takesPreview, needsDevelop: true, differsFromDecode: {
            asked = true
            return true
        }())

        #expect(!develops)
        #expect(!asked)
    }
}

/// The same, on real RAW files named by `SPFK_RAW_SAMPLES`.
@Suite(.tags(.file, .conversion, .rawDevelop), .serialized, .enabled(if: RAWSamples.folder != nil))
struct ImageFormatConverterDevelopRouteFileTests {
    private func develops(_ name: String) async throws -> Bool {
        let input = try #require(RAWSamples.url(name), "\(name) is not in the samples folder")
        let converter = ImageFormatConverter(source: ImageConversionSource(
            input: input,
            output: URL(fileURLWithPath: "/nonexistent").appendingPathComponent(name).appendingPathExtension("jpg"),
            options: ImageConversionOptions(format: UTType.jpeg.identifier)
        ))

        return try await BlockingCallLimiter.shared.run {
            let imageSource = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
            return try converter.developsRAW(imageSource, preview: converter.undevelopablePreview(imageSource))
        }
    }

    /// The iPhone's DNG decodes as it develops, so an unedited one keeps its transcode or rewrap.
    @Test func anUneditedIPhoneDNGIsNotDeveloped() async throws {
        #expect(try await !develops("01195_LCN Image.DNG"))
    }

    /// Core Image applies 0.05 EV to the DC-S5's DNG, which records 0.
    @Test func anUneditedDCS5DNGIsDeveloped() async throws {
        #expect(try await develops("P1061136.dng"))
    }

    @Test func aRAWWithNoDecoderIsNotDeveloped() async throws {
        #expect(try await !develops("_ZR10268.NEF"))
    }
}
