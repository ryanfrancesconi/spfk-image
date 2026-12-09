// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(macOS)
    import SPFKMetadataImage
#endif

extension ImageFormatConverter {
    /// Types a file is copied into, unchanged, when it is already of that type and nothing about it changes.
    static let losslessCopyTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier,
    ]

    /// Of those, the types whose metadata a lossless rewrite changes without losing another field. Into JPEG it
    /// drops the maker notes, into PNG an EXIF GPS field and into TIFF the capture date; and only HEIC honors the
    /// GPS exclusion.
    static let metadataCopyTypeIdentifiers: Set<String> = [UTType.heic.identifier]

    /// The types a resolution is written into by a lossless copy keeping every field, the overlay and the GPS
    /// exclusion honored. TIFF loses its EXIF time zone offsets there and keeps its GPS, so it rewraps.
    static let resolutionCopyTypeIdentifiers: Set<String> = [UTType.jpeg.identifier, UTType.heic.identifier]

    /// Whether a file already of `type` can be copied under `metadata`: as it is with nothing to change, or
    /// rewritten in place where the change is lossless. Strip All never copies.
    static func copiesLosslessly(_ type: UTType, metadata: ImageMetadataCopyScheme, hasOverlay: Bool, setsResolution: Bool = false) -> Bool {
        guard losslessCopyTypeIdentifiers.contains(type.identifier) else { return false }

        if setsResolution {
            return metadata != .stripAll && resolutionCopyTypeIdentifiers.contains(type.identifier)
        }

        switch metadata {
        case .copyAll: return !hasOverlay || metadataCopyTypeIdentifiers.contains(type.identifier)
        case .copyAllExceptLocation: return metadataCopyTypeIdentifiers.contains(type.identifier)
        case .stripAll: return false
        }
    }

    /// The input's bytes, or with metadata or a resolution to change, a lossless rewrite of it.
    func copy(_ imageSource: CGImageSource, index: Int, to url: URL, type: UTType) throws {
        let overlay = try overlayMetadata()

        if let resolution = source.options.resolution {
            #if os(macOS)
                // The byte edit keeps every Photoshop resource but neither removes a location nor writes XMP.
                if type.identifier == UTType.jpeg.identifier, source.options.metadata == .copyAll, overlay == nil {
                    let data = try Data(contentsOf: source.input, options: .mappedIfSafe)
                    try JPEGFileEdit.settingResolution(resolution, in: data).write(to: url, options: .withoutOverwriting)

                    guard let written = CGImageSourceCreateWithURL(url as CFURL, nil), ResolutionEdit.states(resolution, at: 0, of: written) else {
                        throw ImageConversionError.encodeFailed(type.identifier)
                    }

                    return
                }
            #endif

            let metadata = Self.copiedMetadata(imageSource, index: index, overlay: overlay) ?? CGImageMetadataCreateMutable()

            guard ResolutionEdit.write(
                imageSource, metadata: metadata, resolution: resolution, excludesGPS: source.options.metadata == .copyAllExceptLocation,
                to: url, type: type.identifier as CFString
            ),
                let written = CGImageSourceCreateWithURL(url as CFURL, nil),
                ResolutionEdit.states(resolution, at: 0, of: written)
            else { throw ImageConversionError.encodeFailed(type.identifier) }

            #if os(macOS)
                // ImageIO leaves Photoshop's resolution record as it was.
                if type.identifier == UTType.jpeg.identifier {
                    try JPEGFileEdit.settingResolution(resolution, in: Data(contentsOf: url)).write(to: url, options: .atomic)
                }
            #endif

            return
        }

        guard source.options.metadata != .copyAll || overlay != nil else {
            try FileManager.default.copyItem(at: source.input, to: url)
            return
        }

        let metadata = CGImageSourceCopyMetadataAtIndex(imageSource, index, nil) ?? CGImageMetadataCreateMutable()
        try merge(metadata, overlay: overlay, from: source.input, into: url, type: type)
    }
}
