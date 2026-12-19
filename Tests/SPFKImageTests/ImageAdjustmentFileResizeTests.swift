// Copyright Ryan Francesconi. All Rights Reserved.

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKTesting
import SPFKVisualBase
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// Save's resize: the limit measured on the displayed size after crop and orientation, the EXIF size stating
/// what was written, and a resolution written beside it.
@Suite(.tags(.file))
final class ImageAdjustmentFileResizeTests {
    private let directory: URL
    private let renderer = ImageAdjustmentRenderer()
    private let adjustments = ImageAdjustmentDescription()

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spfk-image-file-resize-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Fixtures

    /// A `width × height` sRGB gradient whose EXIF states its pixel size.
    private func source(_ type: UTType, width: Int, height: Int, orientation: Int = 1, resolution: Double? = nil) async throws -> URL {
        let url = directory.appendingPathComponent("source-\(UUID().uuidString)").appendingPathExtension(for: type)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let gradient = try #require(CGGradient(
            colorsSpace: space,
            colors: [CGColor(srgbRed: 0.9, green: 0.3, blue: 0.1, alpha: 1), CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1)] as CFArray,
            locations: nil
        ))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let image = try #require(context.makeImage())

        // A HEIC or AVIF encode blocks on Dispatch work.
        try await BlockingCallLimiter.shared.run {
            let metadata = CGImageMetadataCreateMutable()
            ImageFormatConverter.setPixelDimensions(metadata, width: width, height: height)

            var options: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
            if let resolution { options.merge([kCGImagePropertyDPIWidth: resolution, kCGImagePropertyDPIHeight: resolution]) { $1 } }

            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImageAndMetadata(destination, image, metadata, options as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
        }

        return url
    }

    private func output(_ type: UTType) -> URL {
        directory.appendingPathComponent("resized-\(UUID().uuidString)").appendingPathExtension(for: type)
    }

    private func properties(_ url: URL) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    /// The upright size `url` displays at.
    private func displayed(_ url: URL) throws -> (width: Int, height: Int) {
        let properties = try properties(url)
        let width = try #require(properties[kCGImagePropertyPixelWidth as String] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight as String] as? Int)
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1

        return (5 ... 8).contains(orientation) ? (height, width) : (width, height)
    }

    // MARK: - Size

    @Test func longEdgeReducesToTheLimit() async throws {
        let source = try await source(.jpeg, width: 4032, height: 3024)
        let resized = output(.jpeg)

        try await renderer.renderFile(adjustments, sizeLimit: .longEdge(pixels: 1024), source: source, destination: resized)

        let size = try displayed(resized)
        #expect(size.width == 1024)
        #expect(size.height == 768)
    }

    @Test func limitAppliesToTheCroppedTurnedPicture() async throws {
        let source = try await source(.jpeg, width: 4032, height: 3024)
        let crop = CropEdit(centerX: 0.1, width: 0.5, height: 0.9)
        let full = output(.jpeg)
        let resized = output(.jpeg)

        try await renderer.renderFile(adjustments, orientation: .right, crop: crop, source: source, destination: full)
        try await renderer.renderFile(
            adjustments, orientation: .right, crop: crop, sizeLimit: .longEdge(pixels: 1024), source: source, destination: resized
        )

        // The crop keeps a portrait 2016 × 2722, which the turn shows landscape.
        let unlimited = try displayed(full)
        let expected = try #require(ImageSizeLimit.longEdge(pixels: 1024).limitedSize(width: unlimited.width, height: unlimited.height))
        let size = try displayed(resized)

        #expect(unlimited.width > unlimited.height)
        #expect(size.width == expected.width)
        #expect(size.height == expected.height)
    }

    /// AVIF stores no orientation, so the turn is drawn into the pixels before the resize.
    @Test func limitAppliesToABakedTurn() async throws {
        let source = try await source(AdjustmentFileFixtures.avif, width: 400, height: 300)
        let resized = output(AdjustmentFileFixtures.avif)

        try await renderer.renderFile(adjustments, orientation: .right, sizeLimit: .longEdge(pixels: 100), source: source, destination: resized)

        let properties = try properties(resized)
        #expect(properties[kCGImagePropertyPixelWidth as String] as? Int == 75)
        #expect(properties[kCGImagePropertyPixelHeight as String] as? Int == 100)
    }

    @Test(arguments: [ImageSizeLimit?.none, .longEdge(pixels: 8000), .percent(100)])
    func noReductionRendersFullSize(limit: ImageSizeLimit?) async throws {
        let source = try await source(.jpeg, width: 4032, height: 3024)
        let resized = output(.jpeg)

        try await renderer.renderFile(adjustments, sizeLimit: limit, source: source, destination: resized)

        let size = try displayed(resized)
        #expect(size.width == 4032)
        #expect(size.height == 3024)
    }

    @Test(arguments: [UTType.jpeg, .heic])
    func exifSizeMatchesTheResizedPixels(type: UTType) async throws {
        let source = try await source(type, width: 4032, height: 3024)
        let resized = output(type)

        try await renderer.renderFile(adjustments, sizeLimit: .longEdge(pixels: 1024), source: source, destination: resized)

        let exif = try #require(try properties(resized)[kCGImagePropertyExifDictionary as String] as? [String: Any])
        #expect(exif[kCGImagePropertyExifPixelXDimension as String] as? Int == 1024)
        #expect(exif[kCGImagePropertyExifPixelYDimension as String] as? Int == 768)
    }

    // MARK: - Resolution

    @Test(arguments: [UTType.jpeg, .tiff, .png], [ImageSizeLimit?.none, .longEdge(pixels: 100)])
    func resolutionIsWritten(type: UTType, limit: ImageSizeLimit?) async throws {
        let source = try await source(type, width: 400, height: 300)
        let resized = output(type)

        try await renderer.renderFile(adjustments, sizeLimit: limit, resolution: 300, source: source, destination: resized)

        let resolution = ResolutionFixtures.resolution(of: resized)
        #expect(resolution.width == 300)
        #expect(resolution.height == 300)
        #expect(try displayed(resized).width == (limit == nil ? 400 : 100))
    }

    @Test func noResolutionKeepsTheSourceResolution() async throws {
        let source = try await source(.tiff, width: 400, height: 300)
        let resized = output(.tiff)

        try await renderer.renderFile(adjustments, sizeLimit: .longEdge(pixels: 100), source: source, destination: resized)

        let before = ResolutionFixtures.resolution(of: source)
        let after = ResolutionFixtures.resolution(of: resized)
        #expect(after.width == before.width)
        #expect(after.height == before.height)
    }

    /// A render given no resolution carries the one the source states, resized or cropped.
    @Test(arguments: [UTType.jpeg, .tiff, .png], [true, false])
    func noResolutionKeepsAStatedResolution(type: UTType, resizes: Bool) async throws {
        let source = try await source(type, width: 400, height: 300, resolution: 240)
        let rendered = output(type)
        try #require(ResolutionFixtures.resolution(of: source).width == 240)

        try await renderer.renderFile(
            adjustments, crop: resizes ? CropEdit() : CropEdit(width: 0.5), sizeLimit: resizes ? .longEdge(pixels: 100) : nil,
            source: source, destination: rendered
        )

        let after = ResolutionFixtures.resolution(of: rendered)
        #expect(after.width == 240)
        #expect(after.height == 240)
    }
}
