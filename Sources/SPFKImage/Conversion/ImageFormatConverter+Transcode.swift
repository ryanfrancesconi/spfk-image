// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ImageFormatConverter {
    /// ImageIO's own re-encode, followed where metadata is kept by a lossless rewrite restoring the XMP the
    /// re-encode drops.
    func transcode(
        _ imageSource: CGImageSource,
        index: Int,
        properties: [String: Any],
        to url: URL,
        type: UTType,
        maxPixelSize: Int?
    ) throws {
        let scheme = source.options.metadata
        let overlay = try overlayMetadata()

        // An overlay over an input holding no metadata still needs the rewrite.
        let sourceMetadata = scheme == .stripAll || !Self.mergeTypeIdentifiers.contains(type.identifier)
            ? nil
            : CGImageSourceCopyMetadataAtIndex(imageSource, index, nil) ?? overlay.map { _ in CGImageMetadataCreateMutable() }

        // A sibling in the conversion's own work directory.
        let encoded = sourceMetadata == nil
            ? url
            : url.deletingLastPathComponent().appending(component: "encoded-\(url.lastPathComponent)", directoryHint: .notDirectory)

        guard let destination = CGImageDestinationCreateWithURL(encoded as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageConversionError.unwritableType(type.identifier)
        }

        var options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: source.options.quality,
        ]
        options.merge(Self.resolutionProperties(source.options.resolution)) { $1 }

        if let maxPixelSize {
            options[kCGImageDestinationImageMaxPixelSize] = maxPixelSize
        }

        switch scheme {
        case .copyAll:
            break

        case .copyAllExceptLocation:
            options[kCGImageMetadataShouldExcludeGPS] = true

        case .stripAll:
            options.merge(Self.strippingProperties(properties)) { $1 }
        }

        CGImageDestinationAddImageFromSource(destination, imageSource, index, options as CFDictionary)

        // Copied rather than through kCGImageDestinationPreserveGainMap, which keeps an IOSurface per image
        // for the life of the process. The pixels keep their stored layout, so the map keeps its own.
        if Self.gainMapTypeIdentifiers.contains(type.identifier) {
            Self.addGainMaps(from: imageSource, index: index, orientation: .up, to: destination)
        }

        guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodeFailed(type.identifier) }

        guard let sourceMetadata else { return }

        try merge(sourceMetadata, overlay: overlay, from: encoded, into: url, type: type)
    }

    /// Lossless for a lossless output, and keeps every field the source's metadata holds.
    func rewrap(_ imageSource: CGImageSource, index: Int, properties: [String: Any], to url: URL, type: UTType) throws {
        guard let image = CGImageSourceCreateImageAtIndex(imageSource, index, nil) else {
            throw ImageConversionError.renderFailed
        }

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageConversionError.unwritableType(type.identifier)
        }

        var options: [CFString: Any] = [
            kCGImagePropertyOrientation: source.inputOrientation(properties).rawValue,
        ]
        options.merge(Self.resolutionProperties(source.options.resolution)) { $1 }

        if source.options.metadata == .copyAllExceptLocation {
            options[kCGImageMetadataShouldExcludeGPS] = true
        }

        var metadata = try Self.copiedMetadata(imageSource, index: index, overlay: overlayMetadata())

        if source.options.resolution != nil {
            let written = metadata ?? CGImageMetadataCreateMutable()
            Self.setResolution(written, source.options.resolution)
            metadata = written
        }

        CGImageDestinationAddImageAndMetadata(destination, image, metadata, options as CFDictionary)

        guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodeFailed(type.identifier) }
    }

    /// Leaves the pixels, gain map and orientation as the transcode wrote them. `overlay` is laid over
    /// every namespace, the camera's included.
    func merge(_ metadata: CGImageMetadata, overlay: CGImageMetadata?, from encoded: URL, into url: URL, type: UTType) throws {
        let keepsLocation = source.options.metadata != .copyAllExceptLocation

        guard let encodedSource = CGImageSourceCreateWithURL(encoded as CFURL, nil),
              let merged = Self.mergeMetadata(metadata),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw ImageConversionError.encodeFailed(type.identifier) }

        if let overlay {
            Self.lay(overlay, over: merged)
        }

        Self.setResolution(merged, source.options.resolution)

        var options: [CFString: Any] = [
            kCGImageDestinationMetadata: merged,
            kCGImageDestinationMergeMetadata: true,
        ]

        if !keepsLocation {
            options[kCGImageMetadataShouldExcludeGPS] = true
        }

        guard CGImageDestinationCopyImageSource(destination, encodedSource, options as CFDictionary, nil) else {
            throw ImageConversionError.encodeFailed(type.identifier)
        }
    }
}
