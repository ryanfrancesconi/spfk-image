// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

#if os(macOS)
    import CoreGraphics
    import Foundation
    import SPFKBase
    import SPFKBaseTesting
    import SPFKTesting
    import Testing
    import UniformTypeIdentifiers

    @testable import SPFKImage

    @Suite
    class CGImageTests: BinTestCase {
        @Test func cgImageDataRoundtrip() async throws {
            let url = TestBundleResources.shared.sharksandwich

            let originalImage = try CGImage.contentsOf(url: url)

            let data = try #require(originalImage.jpegRepresentation)
            let newImage = try CGImage.create(from: data)

            #expect(newImage.width == originalImage.width)
            #expect(newImage.height == originalImage.height)
            #expect(newImage.colorSpace == originalImage.colorSpace)
            #expect(newImage.utType == originalImage.utType)
            #expect(newImage.bytesPerRow == originalImage.bytesPerRow)
            #expect(newImage.bitsPerPixel == originalImage.bitsPerPixel)
            #expect(newImage.bitsPerComponent == originalImage.bitsPerComponent)
            #expect(newImage.alphaInfo == originalImage.alphaInfo)
        }

        /// Load the same JPEG twice from disk and verify pixel data matches.
        @Test func hasEqualPixelDataWithJPEGLoadedTwice() async throws {
            let url = TestBundleResources.shared.sharksandwich

            let first = try CGImage.contentsOf(url: url)
            let second = try CGImage.contentsOf(url: url)

            #expect(first.hasEqualPixelData(second))
        }

        /// JPEG re-encoded from memory should NOT match the original pixel data.
        @Test func hasEqualPixelDataFailsAfterReEncoding() async throws {
            let url = TestBundleResources.shared.sharksandwich

            let original = try CGImage.contentsOf(url: url)
            let jpegData = try #require(original.jpegRepresentation)
            let reencoded = try CGImage.create(from: jpegData)

            // Re-encoding introduces lossy compression artifacts
            #expect(!original.hasEqualPixelData(reencoded))
        }

        /// Load a HEIC image twice and verify pixel data comparison works.
        @Test func hasEqualPixelDataWithHEICLoadedTwice() async throws {
            let url = TestBundleResources.shared.sharksandwich_heic

            let first = try CGImage.contentsOf(url: url)
            let second = try CGImage.contentsOf(url: url)

            #expect(first.hasEqualPixelData(second))
        }

        @Test func scale() async throws {
            deleteBinOnExit = true
            let cgImage = try CGImage.contentsOf(url: TestBundleResources.shared.sharksandwich)

            #expect(cgImage.width > 32 && cgImage.height > 32)

            let scaledImage = try #require(cgImage.scaled(to: CGSize(width: 32, height: 32)))

            #expect(scaledImage.width == 32)
            #expect(scaledImage.height == 32)

            try scaledImage.pngRepresentation?.write(to: bin.appendingPathComponent("test.png"))
        }

        // MARK: - Export

        @Test func exportJPEG() async throws {
            deleteBinOnExit = true
            let original = try CGImage.contentsOf(url: TestBundleResources.shared.sharksandwich)
            let outputURL = bin.appendingPathComponent("export.jpg")

            try original.export(utType: .jpeg, to: outputURL)

            let data = try Data(contentsOf: outputURL)
            let reloaded = try CGImage.create(from: data)

            #expect(reloaded.width == original.width)
            #expect(reloaded.height == original.height)
        }

        @Test func exportPNG() async throws {
            deleteBinOnExit = true
            let original = try CGImage.contentsOf(url: TestBundleResources.shared.sharksandwich)
            let outputURL = bin.appendingPathComponent("export.png")

            try original.export(utType: .png, to: outputURL)

            let data = try Data(contentsOf: outputURL)
            let reloaded = try CGImage.create(from: data)

            #expect(reloaded.width == original.width)
            #expect(reloaded.height == original.height)
        }

        @Test func exportTIFF() async throws {
            deleteBinOnExit = true
            let original = try CGImage.contentsOf(url: TestBundleResources.shared.sharksandwich)
            let outputURL = bin.appendingPathComponent("export.tiff")

            try original.export(utType: .tiff, to: outputURL)

            let data = try Data(contentsOf: outputURL)
            let reloaded = try CGImage.create(from: data)

            #expect(reloaded.width == original.width)
            #expect(reloaded.height == original.height)
        }

        @Test func exportUnsupportedTypeThrows() async throws {
            let original = try CGImage.contentsOf(url: TestBundleResources.shared.sharksandwich)
            let outputURL = bin.appendingPathComponent("export.gif")

            #expect(throws: (any Error).self) {
                try original.export(utType: .gif, to: outputURL)
            }
        }

        // MARK: - Fingerprint

        @Test func fingerprintIsConsistentForSameImageLoadedTwice() async throws {
            let url = TestBundleResources.shared.sharksandwich

            let first = try CGImage.contentsOf(url: url)
            let second = try CGImage.contentsOf(url: url)

            let fp1 = try #require(first.fingerprint)
            let fp2 = try #require(second.fingerprint)

            #expect(fp1 == fp2)
        }

        @Test func fingerprintDiffersForDistinctImages() async throws {
            let url = TestBundleResources.shared.sharksandwich

            let original = try CGImage.contentsOf(url: url)
            let scaled = try #require(original.scaled(to: CGSize(width: 64, height: 64)))

            let fp1 = try #require(original.fingerprint)
            let fp2 = try #require(scaled.fingerprint)

            #expect(fp1 != fp2)
        }

        /// Two covers of the same size whose leading rows match - a white band above the
        /// artwork, which is a common layout - must still fingerprint differently.
        /// `ImageDataStore` hardlinks on fingerprint equality, so a match here serves one
        /// album's artwork for another's.
        @Test func fingerprintDiffersWhenOnlyLaterRowsDiffer() async throws {
            let first = try #require(Self.bandedImage(bodyRed: 1))
            let second = try #require(Self.bandedImage(bodyRed: 0))

            let firstBytes = try #require(first.dataProvider?.data as Data?)
            let secondBytes = try #require(second.dataProvider?.data as Data?)

            // The premise: identical leading bytes, different images.
            #expect(firstBytes.prefix(256) == secondBytes.prefix(256))
            #expect(!first.hasEqualPixelData(second))

            #expect(try #require(first.fingerprint) != #require(second.fingerprint))
        }

        /// A 200x200 image with a white top band and a solid body of the given red component.
        private static func bandedImage(bodyRed: CGFloat) -> CGImage? {
            let side = 200
            guard let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }

            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.setFillColor(red: bodyRed, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side - 20))

            return context.makeImage()
        }

        @Test func exportOverwritesExistingFile() async throws {
            deleteBinOnExit = true
            let original = try CGImage.contentsOf(url: TestBundleResources.shared.sharksandwich)
            let outputURL = bin.appendingPathComponent("overwrite.jpg")

            // Write twice - second should overwrite without error
            try original.export(utType: .jpeg, to: outputURL)
            let firstSize = try Data(contentsOf: outputURL).count

            try original.export(utType: .jpeg, to: outputURL)
            let secondSize = try Data(contentsOf: outputURL).count

            #expect(firstSize == secondSize)
        }
    }
#endif
