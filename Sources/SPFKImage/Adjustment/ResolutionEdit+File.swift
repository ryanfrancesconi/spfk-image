// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import SPFKBase
import UniformTypeIdentifiers

#if os(macOS)
    import SPFKMetadataImage
#endif

/// A file's stated resolution, changed without touching its pixels.
public enum ResolutionEdit {
    /// The types ``rewriteFile(source:destination:resolution:)`` can write. A PNG keeps its own `pHYs` through
    /// the rewrite; a TIFF loses its EXIF capture date and time zone to it, and a Photoshop TIFF its layers to a
    /// re-encode.
    public static let losslessRewriteTypes: Set<UTType> = [.jpeg, .heic]

    /// Copies `source` to `destination` with only its resolution changed to `resolution` pixels per inch.
    ///
    /// Every image in the source, with its metadata and auxiliary images, is copied as it is. `destination` must not
    /// exist, and exists afterwards only if this returns; `source` is never written.
    public static func rewriteFile(source: URL, destination: URL, resolution: Double) throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw ImageAdjustmentRenderError.destinationExists
        }

        do {
            let size = try autoreleasepool { try copy(source: source, destination: destination, resolution: resolution) }

            try ImageFileWriting.verify(destination, orientation: size.orientation, width: size.width, height: size.height)
            try verifyEveryImage(of: destination, states: resolution)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func copy(source url: URL, destination: URL, resolution: Double) throws -> (orientation: Int, width: Int, height: Int) {
        // From the bytes, so the type is the content's: a HEIC named `.heif` reads as `public.heif` by URL.
        let data = try Data(contentsOf: url, options: .mappedIfSafe)

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int
        else { throw ImageAdjustmentRenderError.unreadable }

        guard losslessRewriteTypes.contains(where: { $0.identifier == type as String }) else {
            throw ImageAdjustmentRenderError.unwritableType(type as String)
        }

        let geometry = (properties[kCGImagePropertyOrientation as String] as? Int ?? 1, width, height)

        #if os(macOS)
            if type as String == UTType.jpeg.identifier {
                try JPEGFileEdit.settingResolution(resolution, in: data).write(to: destination, options: .withoutOverwriting)
                return geometry
            }
        #endif

        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap { CGImageMetadataCreateMutableCopy($0) }
            ?? CGImageMetadataCreateMutable()

        guard write(source, metadata: metadata, resolution: resolution, excludesGPS: false, to: destination, type: type) else {
            throw ImageAdjustmentRenderError.encodeFailed
        }

        return geometry
    }

    /// `source` copied losslessly into `url` with `metadata` as its whole metadata, stating `resolution`. False when
    /// ImageIO refuses the copy.
    ///
    /// `metadata` replaces the file's rather than merging into it, so it must hold everything to keep.
    static func write(
        _ source: CGImageSource,
        metadata: CGMutableImageMetadata,
        resolution: Double,
        excludesGPS: Bool,
        to url: URL,
        type: CFString
    ) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else { return false }

        ImageFormatConverter.setResolution(metadata, resolution)

        var options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: false,
        ]

        if excludesGPS {
            options[kCGImageMetadataShouldExcludeGPS] = true
        }

        return CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil)
    }

    /// Whether image `index` of `source` states `resolution`, within 0.01.
    static func states(_ resolution: Double, at index: Int, of source: CGImageSource) -> Bool {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]

        return [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight].allSatisfy { key in
            guard let stated = (properties?[key as String] as? NSNumber)?.doubleValue else { return false }
            return abs(stated - resolution) <= 0.01
        }
    }

    static func verifyEveryImage(of url: URL, states resolution: Double) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ImageAdjustmentRenderError.unreadable }

        guard states(resolution, at: 0, of: source) else { throw ImageAdjustmentRenderError.readBackMismatch }

        for index in 1 ..< max(1, CGImageSourceGetCount(source)) where !states(resolution, at: index, of: source) {
            throw ImageAdjustmentRenderError.multipleImages
        }
    }
}
