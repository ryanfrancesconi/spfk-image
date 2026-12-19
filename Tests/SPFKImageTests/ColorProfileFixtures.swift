// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import SPFKBase
import UniformTypeIdentifiers

@testable import SPFKImage

/// Sources in a known color space, generated from `songbird.jpg` into a directory the caller owns.
enum ColorProfileFixtures {
    typealias GenerationError = AdjustmentFileFixtures.GenerationError

    static let iccProfileName = "Display P3"

    /// `songbird.jpg` drawn into `space` and written as `type`, which embeds the profile, with EXIF `ColorSpace` set to
    /// `exifColorSpace` and `photoshop:ICCProfile` to ``iccProfileName`` when asked.
    static func photo(
        in space: CFString,
        type: UTType = .jpeg,
        exifColorSpace: Int?,
        iccProfileProperty: Bool = false,
        name: String,
        in directory: URL
    ) async throws -> URL {
        let spaceName = space as String
        return try await BlockingCallLimiter.shared.run {
            try makePhoto(in: spaceName as CFString, type: type, exifColorSpace: exifColorSpace, iccProfileProperty: iccProfileProperty, name: name, in: directory)
        }
    }

    private static func makePhoto(
        in spaceName: CFString, type: UTType, exifColorSpace: Int?, iccProfileProperty: Bool, name: String, in directory: URL
    ) throws -> URL {
        let url = directory.appendingPathComponent(name).appendingPathExtension(for: type)
        let image = try drawn(AdjustmentFileFixtures.songbird(), into: spaceName)
        let metadata = CGImageMetadataCreateMutable()

        if let exifColorSpace {
            guard CGImageMetadataSetValueMatchingImageProperty(
                metadata, kCGImagePropertyExifDictionary, kCGImagePropertyExifColorSpace, exifColorSpace as CFNumber
            ) else { throw GenerationError(message: "ColorSpace could not be set") }
        }

        if iccProfileProperty {
            guard let tag = CGImageMetadataTagCreate(
                kCGImageMetadataNamespacePhotoshop, kCGImageMetadataPrefixPhotoshop, "ICCProfile" as CFString,
                .string, iccProfileName as CFString
            ), CGImageMetadataSetTagWithPath(metadata, nil, "photoshop:ICCProfile" as CFString, tag)
            else { throw GenerationError(message: "photoshop:ICCProfile could not be set") }
        }

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw GenerationError(message: "no \(type.identifier) destination")
        }

        CGImageDestinationAddImageAndMetadata(destination, image, metadata, nil)

        guard CGImageDestinationFinalize(destination) else { throw GenerationError(message: "\(type.identifier) did not encode") }

        return url
    }

    /// `image` drawn through ColorSync into an 8-bit RGB bitmap in `spaceName`.
    static func drawn(_ image: CGImage, into spaceName: CFString) throws -> CGImage {
        guard let bitmap = try bitmap(image, in: spaceName).makeImage() else { throw GenerationError(message: "no image") }
        return bitmap
    }

    /// `image` drawn through ColorSync into an 8-bit RGBX context in `spaceName`.
    static func bitmap(_ image: CGImage, in spaceName: CFString) throws -> CGContext {
        guard let space = CGColorSpace(name: spaceName),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw GenerationError(message: "no \(spaceName) context") }

        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }

    /// The mean absolute difference per 8-bit channel between `a` and `b`, each drawn into `spaceName`.
    static func meanDifference(_ a: CGImage, _ b: CGImage, in spaceName: CFString) throws -> Double {
        guard a.width == b.width, a.height == b.height else { throw GenerationError(message: "sizes differ") }

        let lhs = try bitmap(a, in: spaceName), rhs = try bitmap(b, in: spaceName)

        guard let l = lhs.data?.assumingMemoryBound(to: UInt8.self), let r = rhs.data?.assumingMemoryBound(to: UInt8.self) else {
            throw GenerationError(message: "no bitmap data")
        }

        var sum = 0
        var count = 0

        for index in 0 ..< a.width * a.height * 4 where index % 4 != 3 {
            sum += abs(Int(l[index]) - Int(r[index]))
            count += 1
        }

        return Double(sum) / Double(count)
    }
}
