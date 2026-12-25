// Copyright Ryan Francesconi. All Rights Reserved.

import Foundation
import ImageIO
import SPFKBase
import UniformTypeIdentifiers

/// Sources holding a resolution, as a camera writes one, for ``ImageFormatConverterResolutionTests``.
enum ResolutionFixtures {
    typealias GenerationError = AdjustmentFileFixtures.GenerationError

    static let sourceResolution: Double = 240
    static let timeZoneOffset = "-07:00"

    /// `songbird.jpg` as a JPEG stating 240 ppi in IFD0, with a capture date, its time zone and a GPS latitude.
    static func cameraJPEG(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("camera.jpg")
        let metadata = CGImageMetadataCreateMutable()

        let values: [(CFString, CFString, CFTypeRef)] = [
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFXResolution, sourceResolution as CFNumber),
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFYResolution, sourceResolution as CFNumber),
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFResolutionUnit, 2 as CFNumber),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal, AdjustmentFileFixtures.captureDate as CFString),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifOffsetTimeOriginal, timeZoneOffset as CFString),
            (kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitude, AdjustmentFileFixtures.latitude as CFNumber),
            (kCGImagePropertyGPSDictionary, kCGImagePropertyGPSLatitudeRef, "N" as CFString),
        ]

        for (dictionary, key, value) in values {
            guard CGImageMetadataSetValueMatchingImageProperty(metadata, dictionary, key, value) else {
                throw GenerationError(message: "\(key) could not be set")
            }
        }

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw GenerationError(message: "no JPEG destination")
        }

        let options: [CFString: Any] = [kCGImagePropertyDPIWidth: sourceResolution, kCGImagePropertyDPIHeight: sourceResolution]
        try CGImageDestinationAddImageAndMetadata(destination, AdjustmentFileFixtures.songbird(), metadata, options as CFDictionary)

        guard CGImageDestinationFinalize(destination) else { throw GenerationError(message: "JPEG did not encode") }

        return url
    }

    /// ``cameraJPEG(in:)`` transcoded by ImageIO into `type`, which carries its resolution.
    static func camera(_ type: UTType, in directory: URL) async throws -> URL {
        let jpeg = try cameraJPEG(in: directory)
        guard type != .jpeg else { return jpeg }

        return try await BlockingCallLimiter.shared.run {
            let url = directory.appendingPathComponent("camera").appendingPathExtension(for: type)

            guard let source = CGImageSourceCreateWithURL(jpeg as CFURL, nil),
                  let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
            else { throw GenerationError(message: "no \(type.identifier) destination") }

            CGImageDestinationAddImageFromSource(destination, source, 0, nil)

            guard CGImageDestinationFinalize(destination) else { throw GenerationError(message: "\(type.identifier) did not encode") }

            return url
        }
    }

    /// The resolution `url`'s primary image states, width and height.
    static func resolution(of url: URL) -> (width: Double?, height: Double?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any]
        else { return (nil, nil) }

        return (
            (properties[kCGImagePropertyDPIWidth as String] as? NSNumber)?.doubleValue,
            (properties[kCGImagePropertyDPIHeight as String] as? NSNumber)?.doubleValue
        )
    }
}
