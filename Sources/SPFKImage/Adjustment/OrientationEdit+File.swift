// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import SPFKBase
import SPFKVisualBase
import UniformTypeIdentifiers

#if os(macOS)
    import SPFKMetadataImage
#endif

extension OrientationEdit {
    /// The types ``rewriteFile(source:destination:)`` can write. ImageIO refuses GIF and AVIF, and has
    /// no destination for WebP, JPEG XL or DNG.
    public static let losslessRewriteTypes: Set<UTType> = [.jpeg, .heic, .png, .tiff]

    /// Whether ``rewriteFile(source:destination:)`` can perform this edit on `url`. ImageIO gives a HEIC
    /// carrying an ISO gain map no orientation but upright, so any other is written by a render instead.
    /// True for a file that cannot be read: the rewrite reports that itself.
    public func rewritesLosslessly(contentsOf url: URL) -> Bool {
        guard #available(macOS 15, iOS 18, *),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) == UTType.heic.identifier as CFString,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return true }

        let orientation = applied(toFileOrientation: properties[kCGImagePropertyOrientation as String] as? Int ?? 1)

        return orientation == 1 || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) == nil
    }

    /// Copies `source` to `destination` with only its orientation tag changed, this edit performed on it.
    ///
    /// Every image in the source, with its metadata and auxiliary images, is copied as it is. A file holding
    /// more than one image is refused unless ImageIO turns them all, which it does for HEIC and not for TIFF.
    /// `destination` must not exist, and exists afterwards only if this returns; `source` is never written.
    public func rewriteFile(source: URL, destination: URL) throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw ImageAdjustmentRenderError.destinationExists
        }

        do {
            let geometry = try autoreleasepool { try copy(source: source, destination: destination) }

            try ImageFileWriting.verify(
                destination, orientation: geometry.orientation, width: geometry.width, height: geometry.height
            )

            try Self.verifyEveryImage(of: destination, orientation: geometry.orientation)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private func copy(source url: URL, destination: URL) throws -> (orientation: Int, width: Int, height: Int) {
        // From the bytes rather than the URL, so the type is the content's: a HEIC named `.heif` reads
        // as `public.heif` by URL, and ImageIO can neither create that type nor copy it into HEIC.
        let data = try Data(contentsOf: url, options: .mappedIfSafe)

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int
        else { throw ImageAdjustmentRenderError.unreadable }

        let orientation = applied(toFileOrientation: properties[kCGImagePropertyOrientation as String] as? Int ?? 1)

        #if os(macOS)
            if type as String == UTType.jpeg.identifier {
                try JPEGFileEdit.settingOrientation(orientation, in: data).write(to: destination, options: .withoutOverwriting)
                return (orientation, width, height)
            }
        #endif

        guard let output = CGImageDestinationCreateWithURL(destination as CFURL, type, 1, nil) else {
            throw ImageAdjustmentRenderError.unwritableType(type as String)
        }

        let options: [CFString: Any] = [kCGImageDestinationOrientation: orientation]

        guard CGImageDestinationCopyImageSource(output, source, options as CFDictionary, nil) else {
            throw ImageAdjustmentRenderError.encodeFailed
        }

        return (orientation, width, height)
    }

    private static func verifyEveryImage(of url: URL, orientation: Int) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ImageAdjustmentRenderError.unreadable }

        for index in 1 ..< max(1, CGImageSourceGetCount(source)) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]

            guard properties?[kCGImagePropertyOrientation as String] as? Int ?? 1 == orientation else {
                throw ImageAdjustmentRenderError.multipleImages
            }
        }
    }
}
