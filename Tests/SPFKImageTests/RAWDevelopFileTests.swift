// Copyright Ryan Francesconi. All Rights Reserved.

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import Testing

@testable import SPFKImage

/// `RAWDevelop` against real RAW files, named by `SPFK_RAW_SAMPLES` (see `RAWSamples`).
///
/// Each test holds a `BlockingCallLimiter` slot: a develop's render blocks its thread on work needing a
/// cooperative thread, as app code's does.
@Suite(.tags(.file, .rawDevelop), .serialized, .enabled(if: RAWSamples.folder != nil))
final class RAWDevelopFileTests: BinTestCase {
    private let quarter = RAWDevelop.Options(scaleFactor: RAWMeasure.scaleFactor)

    private func sample(_ name: String) throws -> URL {
        try #require(RAWSamples.url(name), "\(name) is not in the samples folder")
    }

    private func exposure(_ stops: Double) -> ImageAdjustmentDescription {
        ImageAdjustmentDescription(light: .init(exposure: stops))
    }

    private func measure(_ url: URL, _ adjustments: ImageAdjustmentDescription = ImageAdjustmentDescription()) throws -> RAWMeasure {
        try RAWMeasure(RAWDevelop.develop(contentsOf: url, adjustments: adjustments, options: quarter).image)
    }

    // MARK: - isRAW

    @Test func theContentDecidesWhatIsRAW() async throws {
        try await BlockingCallLimiter.shared.run {
            #expect(try RAWDevelop.isRAW(contentsOf: sample("DSCF4449.RAF")))
            #expect(try RAWDevelop.isRAW(contentsOf: sample("P1061136.dng")))

            let jpeg = TestBundleResources.shared.songbird
            #expect(!RAWDevelop.isRAW(contentsOf: jpeg))

            let disguised = bin.appendingPathComponent("songbird.dng")
            try FileManager.default.copyItem(at: jpeg, to: disguised)
            #expect(!RAWDevelop.isRAW(contentsOf: disguised))
            #expect(throws: RAWDevelopError.unreadable) { try RAWDevelop.develop(contentsOf: disguised) }
        }
    }

    // MARK: - Exposure

    /// Exposure in the develop recovers what the default develop clips, which exposure after it cannot.
    @Test func exposureRecoversHighlights() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("DSCF3303.RAF")

            let defaultDevelop = try RAWDevelop.develop(contentsOf: url, options: quarter)
            let darker = try RAWDevelop.develop(contentsOf: url, adjustments: exposure(-1.5), options: quarter)
            let afterDevelop = ImageAdjustmentRenderer.apply(exposure(-1.5), to: defaultDevelop.image)

            let defaultMeasure = try RAWMeasure(defaultDevelop.image)
            let darkerMeasure = try RAWMeasure(darker.image)
            let afterMeasure = try RAWMeasure(afterDevelop)

            print("DSCF3303 clipped at quarter scale: default \(defaultMeasure.clippedFraction), -1.5 EV \(darkerMeasure.clippedFraction)")

            #expect(darkerMeasure.clippedFraction > 0)
            #expect(darkerMeasure.clippedFraction < defaultMeasure.clippedFraction / 2)
            #expect(darker.remaining.light.exposure == 0)
            #expect(try #require(darkerMeasure.largestDifference(from: afterMeasure)) > 0.3)
        }
    }

    @Test func aNeutralDevelopIsTheDefaultDevelop() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("01195_LCN Image.DNG")

            let developed = try RAWDevelop.develop(contentsOf: url)
            let bare = try #require(CIRAWFilter(imageURL: url)?.outputImage)

            #expect(developed.remaining.isEmpty)
            #expect(try #require(RAWMeasure(developed.image).largestDifference(from: RAWMeasure(bare))) == 0)
        }
    }

    // MARK: - Orientation

    @Test func theOutputIsUprightUnlessAskedForStoredPixels() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("P1061136.dng")
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any])
            let width = try #require(properties[kCGImagePropertyPixelWidth as String] as? Int)
            let height = try #require(properties[kCGImagePropertyPixelHeight as String] as? Int)
            let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1

            let displayed = ImageFormatConverter.displayedSize(width: width, height: height, orientation: orientation)

            let upright = try RAWDevelop.develop(contentsOf: url).image.extent
            #expect(Int(upright.width) == displayed.width)
            #expect(Int(upright.height) == displayed.height)

            let stored = try RAWDevelop.develop(contentsOf: url, options: .init(orientation: .up)).image.extent
            #expect(Int(stored.width) == width)
            #expect(Int(stored.height) == height)
        }
    }

    // MARK: - Decoder version

    @Test func aDecoderVersionChangesTheDevelop() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("01195_LCN Image.DNG")
            let versions = try #require(RAWDevelop.decoderVersions(contentsOf: url))

            #expect(versions.supported.count > 1)
            #expect(versions.supported.contains(versions.current))

            let first = try #require(versions.supported.first)
            try #require(first != versions.current)

            // The as-shot white under each version, read after the version is set.
            for version in [first, versions.current] {
                let filter = try #require(CIRAWFilter(imageURL: url))
                filter.decoderVersion = CIRAWDecoderVersion(rawValue: version)
                print("01195 decoder \(version): as-shot \(filter.neutralTemperature) K, tint \(filter.neutralTint)")
            }

            let pinned = try RAWMeasure(RAWDevelop.develop(contentsOf: url, decoderVersion: first, options: quarter).image)
            let current = try measure(url)

            print("01195 mean luminance: \(first) \(pinned.meanLuminance), \(versions.current) \(current.meanLuminance)")
            #expect(abs(pinned.meanLuminance - current.meanLuminance) > 0.01)

            #expect(throws: RAWDevelopError.unsupportedDecoderVersion("not-a-version")) {
                try RAWDevelop.develop(contentsOf: url, decoderVersion: "not-a-version")
            }
        }
    }

    // MARK: - White balance and noise reduction

    @Test func temperatureAndTintReachTheFilter() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("DSCF4449.RAF")

            let neutral = try measure(url)
            let warmer = try measure(url, ImageAdjustmentDescription(color: .init(temperature: 0.5)))
            let cooler = try measure(url, ImageAdjustmentDescription(color: .init(temperature: -0.5)))
            let magenta = try measure(url, ImageAdjustmentDescription(color: .init(tint: 0.5)))

            func redOverBlue(_ m: RAWMeasure) -> Double { m.meanRed / m.meanBlue }
            func magentaOverGreen(_ m: RAWMeasure) -> Double { (m.meanRed + m.meanBlue) / m.meanGreen }

            #expect(redOverBlue(warmer) > redOverBlue(neutral))
            #expect(redOverBlue(cooler) < redOverBlue(neutral))
            #expect(magentaOverGreen(magenta) > magentaOverGreen(neutral))
        }
    }

    @Test func noiseReductionReachesTheFilter() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("DSCF4449.RAF")
            let half = RAWDevelop.Options(scaleFactor: 0.5)

            let plain = try RAWDevelop.develop(contentsOf: url, options: half)
            let reduced = try RAWDevelop.develop(contentsOf: url, adjustments: ImageAdjustmentDescription(detail: .init(noiseReduction: 1)), options: half)

            #expect(reduced.remaining.detail.noiseReduction == 0)
            #expect(try #require(RAWMeasure(reduced.image).largestDifference(from: RAWMeasure(plain.image))) > 0)

            let plainNoise = try RAWMeasure.highFrequency(plain.image)
            let reducedNoise = try RAWMeasure.highFrequency(reduced.image)
            print("DSCF4449 high frequency at half scale: plain \(plainNoise), noise reduction 1 \(reducedNoise)")
            #expect(reducedNoise < plainNoise)
        }
    }

    @Test func scaleFactorScalesTheOutput() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("DSCF4449.RAF")

            let full = try RAWDevelop.develop(contentsOf: url).image.extent
            let half = try RAWDevelop.develop(contentsOf: url, options: .init(scaleFactor: 0.5)).image.extent

            #expect(abs(half.width - full.width / 2) <= 1)
            #expect(abs(half.height - full.height / 2) <= 1)
        }
    }

    @Test func aSessionCarriesNoSettingsOver() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("DSCF4449.RAF")
            let adjusted = ImageAdjustmentDescription(light: .init(exposure: -1.5), color: .init(temperature: 0.5))

            let session = try RAWDevelop.Session(contentsOf: url)
            _ = try RAWMeasure(session.develop(adjusted, options: quarter).image)
            let reused = try RAWMeasure(session.develop(ImageAdjustmentDescription(), options: quarter).image)

            let fresh = try RAWMeasure(RAWDevelop.Session(contentsOf: url).develop(ImageAdjustmentDescription(), options: quarter).image)

            // Assigning the as-shot white back, even unchanged, moves a channel by about 6e-7.
            #expect(try #require(reused.largestDifference(from: fresh)) < 1e-5)
        }
    }

    // MARK: - White balance from a point

    private let half = RAWDevelop.Options(scaleFactor: 0.5)

    /// Red and blue over green, averaged in linear light over a 13 px box centered on `point`.
    private func chroma(_ image: CIImage, at point: CGPoint) throws -> (red: Double, blue: Double) {
        let extent = image.extent
        let center = CGPoint(x: extent.minX + point.x * extent.width, y: extent.minY + (1 - point.y) * extent.height)
        let box = CGRect(x: center.x - 6, y: center.y - 6, width: 13, height: 13)

        let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: box)])
        let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))

        var pixel = [Float](repeating: 0, count: 4)
        RAWMeasure.context.render(
            average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: space
        )
        try #require(pixel[1] > 0)
        return (Double(pixel[0] / pixel[1]), Double(pixel[2] / pixel[1]))
    }

    @Test func aPickedPointDevelopsGray() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("P1061136.dng")
            let session = try RAWDevelop.Session(contentsOf: url)

            for point in [CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.5, y: 0.5)] {
                let picked = try session.whiteBalance(atUnitPoint: point, options: half)
                let adjustments = ImageAdjustmentDescription(color: .init(temperature: picked.temperature, tint: picked.tint))
                let developed = try session.develop(adjustments, options: half)
                let measured = try chroma(developed.image, at: point)

                print("P1061136 pick at \(point): Temperature \(picked.temperature), Tint \(picked.tint), R/G \(measured.red), B/G \(measured.blue)")
                #expect(abs(measured.red - 1) < 0.04)
                #expect(abs(measured.blue - 1) < 0.04)
            }
        }
    }

    @Test func aPickDoesNotDependOnTheWhiteAlreadySet() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("P1061136.dng")
            let point = CGPoint(x: 0.3, y: 0.4)

            let fresh = try RAWDevelop.Session(contentsOf: url).whiteBalance(atUnitPoint: point, options: half)

            let session = try RAWDevelop.Session(contentsOf: url)
            _ = try session.develop(ImageAdjustmentDescription(color: .init(temperature: 0.6)), options: half)
            let warmed = try session.whiteBalance(atUnitPoint: point, options: half)

            #expect(abs(warmed.temperature - fresh.temperature) < 1e-6)
            #expect(abs(warmed.tint - fresh.tint) < 1e-6)
        }
    }

    @Test func aPickLeavesTheSessionAsItWas() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("P1061136.dng")
            let session = try RAWDevelop.Session(contentsOf: url)

            _ = try session.whiteBalance(atUnitPoint: CGPoint(x: 0.5, y: 0.5), options: half)
            let afterPick = try RAWMeasure(session.develop(ImageAdjustmentDescription(), options: quarter).image)
            let freshDevelop = try RAWMeasure(RAWDevelop.Session(contentsOf: url).develop(ImageAdjustmentDescription(), options: quarter).image)

            #expect(try #require(afterPick.largestDifference(from: freshDevelop)) <= 1e-5)
        }
    }

    @Test func aPointOutsideTheImageThrows() async throws {
        try await BlockingCallLimiter.shared.run {
            let session = try RAWDevelop.Session(contentsOf: sample("P1061136.dng"))
            #expect(throws: RAWDevelopError.pointOutsideImage) {
                try session.whiteBalance(atUnitPoint: CGPoint(x: 1.2, y: 0.5), options: half)
            }
        }
    }

    // MARK: - The RAW section

    private func raw(colorNoise: Double = 0, moire: Double = 0) -> ImageAdjustmentDescription {
        ImageAdjustmentDescription(raw: .init(colorNoiseReduction: colorNoise, moireReduction: moire))
    }

    /// The 1024 px center of a full-scale develop, where Apple's develop applies these at full strength.
    private func center(_ session: RAWDevelop.Session, _ adjustments: ImageAdjustmentDescription) throws -> RAWMeasure {
        let image = try session.develop(adjustments).image
        let extent = image.extent
        let crop = CGRect(x: extent.midX - 512, y: extent.midY - 512, width: 1024, height: 1024).integral
        return try RAWMeasure(image.cropped(to: crop))
    }

    /// The mean distance of red and blue, each less green, from their 3x3 neighborhood mean: color speckle.
    private func chromaHighFrequency(_ m: RAWMeasure) -> Double {
        func chroma(_ x: Int, _ y: Int, _ channel: Int) -> Float {
            let i = (y * m.width + x) * 4
            return m.pixels[i + channel] - m.pixels[i + 1]
        }

        var sum = 0.0
        var count = 0
        for y in 1 ..< m.height - 1 {
            for x in 1 ..< m.width - 1 {
                for channel in [0, 2] {
                    var neighborhood: Float = 0
                    for dy in -1 ... 1 { for dx in -1 ... 1 { neighborhood += chroma(x + dx, y + dy, channel) } }
                    sum += Double(abs(chroma(x, y, channel) - neighborhood / 9))
                    count += 1
                }
            }
        }
        return sum / Double(count)
    }

    @Test func lessMoireReductionShowsFalseColor() async throws {
        try await BlockingCallLimiter.shared.run {
            let session = try RAWDevelop.Session(contentsOf: sample("P1061136.dng"))

            let base = try center(session, ImageAdjustmentDescription())
            let less = try center(session, raw(moire: -1))
            let more = try center(session, raw(moire: 1))

            let speckle = (base: chromaHighFrequency(base), less: chromaHighFrequency(less))
            print("P1061136 moire chroma high frequency: as shot \(speckle.base), -1 \(speckle.less)")

            #expect(speckle.less > speckle.base)
            #expect(try #require(more.meanDifference(from: base)) < #require(less.meanDifference(from: base)))
        }
    }

    @Test func colorNoiseReductionReachesTheFilter() async throws {
        try await BlockingCallLimiter.shared.run {
            let session = try RAWDevelop.Session(contentsOf: sample("DSCF3303.RAF"))

            let base = chromaHighFrequency(try center(session, ImageAdjustmentDescription()))
            let less = chromaHighFrequency(try center(session, raw(colorNoise: -1)))
            let more = chromaHighFrequency(try center(session, raw(colorNoise: 1)))
            print("DSCF3303 color noise chroma high frequency: -1 \(less), as shot \(base), +1 \(more)")

            #expect(less > base)
            #expect(more < base)
        }
    }

    @Test func everySampleSupportsNoiseAndMoireReduction() async throws {
        try await BlockingCallLimiter.shared.run {
            for name in ["DSCF3303.RAF", "DSCF4449.RAF", "P1061136.dng", "01195_LCN Image.DNG"] {
                let session = try RAWDevelop.Session(contentsOf: sample(name))
                #expect(session.supportedDevelopParameters.isSuperset(of: [.colorNoiseReduction, .moireReduction]), "\(name)")
            }
        }
    }

    /// Lens correction is offered where the file's develop supports it, which `DSCF3303.RAF`'s does not.
    @Test func lensCorrectionIsOfferedOnlyWhereTheFileSupportsIt() async throws {
        try await BlockingCallLimiter.shared.run {
            for name in ["DSCF3303.RAF", "DSCF4449.RAF", "P1061136.dng", "01195_LCN Image.DNG"] {
                let url = try sample(name)
                let filter = try #require(CIRAWFilter(imageURL: url))
                let session = try RAWDevelop.Session(contentsOf: url)

                #expect(session.supportedDevelopParameters.contains(.lensCorrection) == filter.isLensCorrectionSupported, "\(name)")
            }

            let unsupported = try RAWDevelop.Session(contentsOf: sample("DSCF3303.RAF"))
            #expect(!unsupported.supportedDevelopParameters.contains(.lensCorrection))
        }
    }

    @Test func lensCorrectionOffChangesTheDevelop() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("DSCF4449.RAF")
            let filter = try #require(CIRAWFilter(imageURL: url))
            try #require(filter.isLensCorrectionSupported)

            let asShot = try measure(url)
            let off = try measure(url, ImageAdjustmentDescription(raw: .init(lensCorrection: -1)))
            let on = try measure(url, ImageAdjustmentDescription(raw: .init(lensCorrection: 1)))

            let mean = try #require(off.meanDifference(from: asShot))
            let share = try #require(off.shareDiffering(from: asShot, by: 2.0 / 255))
            print("DSCF4449 lens correction off against as shot, quarter scale: mean \(mean), share above 2/255 \(share)")

            #expect(mean > 0.01)
            // The setting the file develops with by default develops as As Shot does.
            let asShotSetting = filter.isLensCorrectionEnabled ? on : off
            #expect(try #require(asShotSetting.largestDifference(from: asShot)) <= 1e-5)
        }
    }

    @Test func aRAWValueDoesNotCarryOver() async throws {
        try await BlockingCallLimiter.shared.run {
            let url = try sample("P1061136.dng")
            let session = try RAWDevelop.Session(contentsOf: url)

            _ = try session.develop(
                ImageAdjustmentDescription(raw: .init(colorNoiseReduction: -1, moireReduction: -1, lensCorrection: -1)), options: quarter
            )
            let afterward = try RAWMeasure(session.develop(ImageAdjustmentDescription(), options: quarter).image)
            let fresh = try RAWMeasure(RAWDevelop.Session(contentsOf: url).develop(ImageAdjustmentDescription(), options: quarter).image)

            #expect(try #require(afterward.largestDifference(from: fresh)) <= 1e-5)
        }
    }
}
