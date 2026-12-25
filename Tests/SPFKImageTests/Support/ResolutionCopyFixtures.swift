// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import SPFKBase
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// Sources and read-backs for a resolution written without re-encoding.
enum ResolutionCopyFixtures {
    typealias GenerationError = AdjustmentFileFixtures.GenerationError

    /// A capture date with its time zone, a GPS latitude and `dc:subject`, as a camera and a library write them.
    static func tags() throws -> CGMutableImageMetadata {
        let metadata = CGImageMetadataCreateMutable()

        let values: [(CFString, CFString, CFTypeRef)] = [
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal, AdjustmentFileFixtures.captureDate as CFString),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifOffsetTimeOriginal, ResolutionFixtures.timeZoneOffset as CFString),
            (kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitude, AdjustmentFileFixtures.latitude as CFNumber),
            (kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitudeRef, "N" as CFString),
            (kCGImagePropertyGPSDictionary, kCGImagePropertyGPSImgDirection, 160.5 as CFNumber),
            (kCGImagePropertyGPSDictionary, kCGImagePropertyGPSImgDirectionRef, "T" as CFString),
        ]

        for (dictionary, key, value) in values {
            guard CGImageMetadataSetValueMatchingImageProperty(metadata, dictionary, key, value) else {
                throw GenerationError(message: "\(key) could not be set")
            }
        }

        guard let subject = CGImageMetadataTagCreate(
            kCGImageMetadataNamespaceDublinCore, kCGImageMetadataPrefixDublinCore, "subject" as CFString,
            .arrayUnordered, AdjustmentFileFixtures.keywords as CFArray
        ), CGImageMetadataSetTagWithPath(metadata, nil, "dc:subject" as CFString, subject)
        else { throw GenerationError(message: "dc:subject could not be set") }

        return metadata
    }

    /// `songbird.jpg` as `type`, turned by orientation 6 and carrying ``tags()``.
    static func tagged(_ type: UTType, in directory: URL) async throws -> URL {
        try await BlockingCallLimiter.shared.run {
            let url = directory.appendingPathComponent("tagged").appendingPathExtension(for: type)

            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
                throw GenerationError(message: "no \(type.identifier) destination")
            }

            let options: [CFString: Any] = [kCGImagePropertyOrientation: 6]
            try CGImageDestinationAddImageAndMetadata(destination, AdjustmentFileFixtures.songbird(), tags(), options as CFDictionary)

            guard CGImageDestinationFinalize(destination) else { throw GenerationError(message: "\(type.identifier) did not encode") }

            return url
        }
    }

    /// A HEIC with an ISO gain map, carrying ``tags()``.
    @available(macOS 15, iOS 18, *)
    static func taggedGainMappedHEIC(in directory: URL) async throws -> URL {
        let mapped = try await AdjustmentFileFixtures.gainMapped(.heic, format: .iso, in: directory)
        let url = directory.appendingPathComponent("tagged-gain-map.heic")

        return try await BlockingCallLimiter.shared.run {
            guard let source = CGImageSourceCreateWithURL(mapped as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let gainMap = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap),
                  let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
            else { throw GenerationError(message: "no gain-mapped HEIC") }

            let metadata = try tags()

            if let own = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                ImageFormatConverter.lay(own, over: metadata)
            }

            CGImageDestinationAddImageAndMetadata(destination, image, metadata, nil)
            CGImageDestinationAddAuxiliaryDataInfo(destination, kCGImageAuxiliaryDataTypeISOGainMap, gainMap)

            guard CGImageDestinationFinalize(destination) else { throw GenerationError(message: "HEIC did not encode") }

            return url
        }
    }

    static func properties(_ url: URL) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    static func exif(_ url: URL) throws -> [String: Any] {
        try properties(url)[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
    }

    /// Whether `url` states a location anywhere: its GPS dictionary, or an `exif:GPS*` XMP property.
    static func statesLocation(_ url: URL) throws -> Bool {
        guard try properties(url)[kCGImagePropertyGPSDictionary as String] == nil else { return true }

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return false }

        var found = false

        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, _ in
            if (path as String).hasPrefix("exif:GPS") { found = true }
            return !found
        }

        return found
    }

    /// How many `dc:subject` keywords `url` holds; nil for none.
    static func keywordCount(_ url: URL) throws -> Int? {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        let value = metadata.flatMap { CGImageMetadataCopyTagWithPath($0, nil, "dc:subject" as CFString) }.flatMap { CGImageMetadataTagCopyValue($0) }

        return (value as? [Any])?.count
    }

    static func pixelsMatch(_ a: URL, _ b: URL) throws -> Bool {
        let lhs = try #require(CGImageSourceCreateWithURL(a as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let rhs = try #require(CGImageSourceCreateWithURL(b as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        return try ColorProfileFixtures.meanDifference(lhs, rhs, in: CGColorSpace.sRGB) == 0
    }

    /// `url`'s type as its bytes say.
    static func contentType(of url: URL) throws -> String? {
        let source = try #require(CGImageSourceCreateWithData(try Data(contentsOf: url) as CFData, nil))
        return CGImageSourceGetType(source) as String?
    }

    /// A JPEG's bytes from its last start-of-scan marker on: the entropy-coded image, which a re-encode rewrites.
    static func scanData(of url: URL) throws -> Data {
        let data = try Data(contentsOf: url)
        let bytes = [UInt8](data)

        let start = try #require(stride(from: bytes.count - 2, through: 0, by: -1).first { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xDA })
        return data.subdata(in: start ..< data.count)
    }
}
