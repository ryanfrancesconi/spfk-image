// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import ImageIO
import SPFKBase
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// A resolution set in the options reads back from every output type that keeps one, on every route. Sources state
/// 240 ppi, as a camera's do.
@Suite(.tags(.file, .conversion))
final class ImageFormatConverterResolutionTests: BinTestCase {
    static let sources: [UTType] = [.jpeg, .heic, .png, .tiff]

    static let gif = UTType.gif.identifier
    static let jpeg2000 = "public.jpeg-2000"

    /// The kept types, then two that are not.
    static let outputs = [
        UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier,
        "public.avif", "com.adobe.photoshop-image", "com.microsoft.bmp", gif, jpeg2000,
    ]

    static let schemes: [ImageMetadataCopyScheme] = [.copyAll, .stripAll]

    /// No resize; the long edge, which transcodes into HEIC; and into HEIC the short edge, which renders.
    static func limits(into identifier: String) -> [ImageSizeLimit?] {
        identifier == UTType.heic.identifier ? [nil, .longEdge(pixels: 800), .shortEdge(pixels: 600)] : [nil, .longEdge(pixels: 800)]
    }

    private struct Cell: CustomStringConvertible {
        let source: UTType
        let limit: ImageSizeLimit?
        let read: (width: Double?, height: Double?)

        var description: String { "\(source.preferredFilenameExtension ?? source.identifier), \(limit.map { "\($0)" } ?? "no resize")" }
    }

    /// Every source converted into `identifier` at every limit, with `resolution`.
    private func convertEverySource(into identifier: String, scheme: ImageMetadataCopyScheme, resolution: Double?) async throws -> [Cell] {
        let type = try #require(UTType(identifier))
        var cells: [Cell] = []

        for source in Self.sources {
            let directory = bin.appending(component: "\(source.identifier)-\(scheme.rawValue)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let input = try await ResolutionFixtures.camera(source, in: directory)

            let read = ResolutionFixtures.resolution(of: input)
            try #require(read.width == ResolutionFixtures.sourceResolution && read.height == ResolutionFixtures.sourceResolution)

            for (index, limit) in Self.limits(into: identifier).enumerated() {
                let output = directory.appending(component: "out-\(index)", directoryHint: .notDirectory).appendingPathExtension(for: type)
                let options = ImageConversionOptions(format: identifier, sizeLimit: limit, resolution: resolution, metadata: scheme)
                let written = try await ImageFormatConverter(source: ImageConversionSource(input: input, output: output, options: options)).convert()

                cells.append(Cell(source: source, limit: limit, read: ResolutionFixtures.resolution(of: written.output)))
            }
        }

        return cells
    }

    private static func matches(_ read: (width: Double?, height: Double?), _ expected: Double?) -> Bool {
        guard let expected else { return read.width == nil && read.height == nil }
        guard let width = read.width, let height = read.height else { return false }
        return abs(width - expected) < 0.01 && abs(height - expected) < 0.01
    }

    // MARK: - Set

    @Test(arguments: outputs, schemes)
    func aSetResolutionReadsBackWhereTheTypeKeepsOne(identifier: String, scheme: ImageMetadataCopyScheme) async throws {
        let type = try #require(UTType(identifier))
        let carries = ImageConversionFormats().carriesResolution(type)

        // Pinned: GIF keeps one only with metadata, and JPEG 2000 always states 72.
        let expected: Double? = switch identifier {
        case Self.gif: scheme == .copyAll ? 300 : nil
        case Self.jpeg2000: 72
        default: 300
        }

        #expect(carries == ![Self.gif, Self.jpeg2000].contains(identifier))

        for cell in try await convertEverySource(into: identifier, scheme: scheme, resolution: 300) {
            #expect(Self.matches(cell.read, expected), "\(cell): read \(cell.read)")
        }
    }

    // MARK: - Not set

    /// What each output kept of the source's 240 before a resolution could be set, pinned.
    static func keptWithoutAResolution(source: UTType, output identifier: String, scheme: ImageMetadataCopyScheme, limit: ImageSizeLimit?) -> Double? {
        let kept = ResolutionFixtures.sourceResolution
        let stripped = scheme == .stripAll

        switch identifier {
        case jpeg2000:
            return 72
        case gif, "public.avif":
            return stripped ? nil : kept
        case UTType.tiff.identifier:
            // The rewrap drops it; only a copy keeps it.
            return limit == nil && (stripped || source == .tiff) ? kept : nil
        case UTType.heic.identifier:
            if case .shortEdge = limit, stripped { return nil }
            return kept
        case UTType.jpeg.identifier:
            guard stripped else { return kept }
            return limit != nil ? nil : source == .heic ? 72 : kept
        case "com.microsoft.bmp" where !stripped:
            return limit == nil ? kept : nil
        default:
            return !stripped || limit == nil ? kept : nil
        }
    }

    @Test(arguments: outputs, schemes)
    func withoutAResolutionEachOutputKeepsWhatItDid(identifier: String, scheme: ImageMetadataCopyScheme) async throws {
        for cell in try await convertEverySource(into: identifier, scheme: scheme, resolution: nil) {
            let expected = Self.keptWithoutAResolution(source: cell.source, output: identifier, scheme: scheme, limit: cell.limit)
            #expect(Self.matches(cell.read, expected), "\(cell): read \(cell.read), expected \(expected.map { "\($0)" } ?? "none")")
        }
    }

    // MARK: - Other fields

    /// The time zone offset the output keeps, read back.
    private func timeZoneOffset(into identifier: String, resolution: Double?) async throws -> String? {
        let type = try #require(UTType(identifier))
        let input = try ResolutionFixtures.cameraJPEG(in: bin)
        let output = bin.appending(component: "zoned-\(resolution.map { "\(Int($0))" } ?? "none")", directoryHint: .notDirectory)
            .appendingPathExtension(for: type)
        let options = ImageConversionOptions(format: identifier, resolution: resolution)

        let written = try await ImageFormatConverter(source: ImageConversionSource(input: input, output: output, options: options)).convert()

        let source = try #require(CGImageSourceCreateWithURL(written.output as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]

        return exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String
    }

    /// Rewriting the camera namespaces drops the time zone offset, so the resolution is written without doing so. A
    /// TIFF keeps the offset; a PSD loses it either way.
    @Test(arguments: ["com.adobe.photoshop-image", UTType.tiff.identifier])
    func aSetResolutionKeepsTheTimeZoneOffsetAsBefore(identifier: String) async throws {
        let without = try await timeZoneOffset(into: identifier, resolution: nil)
        let with = try await timeZoneOffset(into: identifier, resolution: 300)

        #expect(with == without)
        #expect((with == ResolutionFixtures.timeZoneOffset) == (identifier == UTType.tiff.identifier))
    }

    @Test func theResolutionIsSanitizedAndRoundTrips() throws {
        #expect(ImageConversionOptions(resolution: 0).resolution == nil)
        #expect(ImageConversionOptions(resolution: -72).resolution == nil)
        #expect(ImageConversionOptions(resolution: .nan).resolution == nil)
        #expect(ImageConversionOptions(resolution: .infinity).resolution == nil)
        #expect(ImageConversionOptions(resolution: 10001).resolution == nil)
        #expect(ImageConversionOptions(resolution: 10000).resolution == 10000)

        var options = ImageConversionOptions(resolution: 300)
        options.resolution = 0
        #expect(options.resolution == nil)

        let encoded = try JSONEncoder().encode(ImageConversionOptions(resolution: 240.5))
        #expect(try JSONDecoder().decode(ImageConversionOptions.self, from: encoded).resolution == 240.5)
        #expect(try JSONDecoder().decode(ImageConversionOptions.self, from: Data("{}".utf8)).resolution == nil)
    }
}
