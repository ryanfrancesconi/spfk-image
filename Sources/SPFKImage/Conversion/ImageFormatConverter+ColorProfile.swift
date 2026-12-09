// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation
import ImageIO

extension ImageFormatConverter {
    static let exifColorSpaceSRGB = 1
    static let exifColorSpaceUncalibrated = 65535

    /// The space a render writes: a gray source stays gray where `keepsGray`, any other source goes into `target`,
    /// and without a target an RGB or gray source keeps its own space and anything else is written as sRGB.
    static func outputColorSpace(source: CGColorSpace?, isRGBOrGray: Bool, target: CGColorSpace?, keepsGray: Bool) -> CGColorSpace? {
        let own = isRGBOrGray ? source : nil

        if keepsGray, let own, own.model == .monochrome {
            return own
        }

        return target ?? own ?? CGColorSpace(name: CGColorSpace.sRGB)
    }

    /// Whether a source decoding to `space` is already in `target` and says so. ImageIO decodes an untagged
    /// JPEG or HEIC as named sRGB, so sRGB counts only when EXIF declares it; any other named space comes
    /// from a profile the file holds.
    static func isAlreadyIn(_ target: CGColorSpace, space: CGColorSpace?, exifColorSpace: Int?, hasProfileName: Bool) -> Bool {
        guard let space, CFEqual(space, target) else { return false }

        if let sRGB = CGColorSpace(name: CGColorSpace.sRGB), CFEqual(target, sRGB) {
            return exifColorSpace == exifColorSpaceSRGB
        }

        return hasProfileName
    }

    /// Whether an ImageIO type's output needs a render to be written in `target`. A gray source stays gray.
    func convertsColor(into target: CGColorSpace?, _ imageSource: CGImageSource, index: Int, properties: [String: Any]) -> Bool {
        guard let target else { return false }

        let colorModel = properties[kCGImagePropertyColorModel as String] as? String
        guard colorModel != kCGImagePropertyColorModelGray as String else { return false }

        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]

        return !Self.isAlreadyIn(
            target,
            space: CGImageSourceCreateImageAtIndex(imageSource, index, nil)?.colorSpace,
            exifColorSpace: exif?[kCGImagePropertyExifColorSpace as String] as? Int,
            hasProfileName: properties[kCGImagePropertyProfileName as String] != nil
        )
    }

    /// EXIF's color space value for pixels written in `space`; nil for a space EXIF does not describe, such as gray.
    static func exifColorSpace(for space: CGColorSpace?) -> Int? {
        guard let space, space.model == .rgb else { return nil }
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB), CFEqual(space, sRGB) else { return exifColorSpaceUncalibrated }
        return exifColorSpaceSRGB
    }

    /// States `written` in EXIF and its XMP copy, and drops `photoshop:ICCProfile`, which names the source's
    /// profile, once the pixels are in another space.
    static func setColorSpace(_ metadata: CGMutableImageMetadata, written: CGColorSpace?, source: CGColorSpace?) {
        guard let value = exifColorSpace(for: written) else { return }

        CGImageMetadataSetValueMatchingImageProperty(
            metadata, kCGImagePropertyExifDictionary, kCGImagePropertyExifColorSpace, value as CFNumber
        )

        if let written, let source, !CFEqual(written, source) {
            CGImageMetadataRemoveTagWithPath(metadata, nil, "photoshop:ICCProfile" as CFString)
        }
    }
}
