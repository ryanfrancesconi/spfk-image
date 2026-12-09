// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ImageFormatConverter {
    /// Types a file is copied into, unchanged, when it is already of that type and nothing about it changes.
    static let losslessCopyTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, UTType.tiff.identifier,
    ]

    /// Of those, the types whose metadata a lossless rewrite changes without losing another field. Into JPEG it
    /// drops the maker notes, into PNG an EXIF GPS field and into TIFF the capture date; and only HEIC honors the
    /// GPS exclusion.
    static let metadataCopyTypeIdentifiers: Set<String> = [UTType.heic.identifier]

    /// Whether a file already of `type` can be copied under `metadata`: as it is with nothing to change, or
    /// rewritten in place where the change is lossless. Strip All never copies.
    static func copiesLosslessly(_ type: UTType, metadata: ImageMetadataCopyScheme, hasOverlay: Bool) -> Bool {
        guard losslessCopyTypeIdentifiers.contains(type.identifier) else { return false }

        switch metadata {
        case .copyAll: return !hasOverlay || metadataCopyTypeIdentifiers.contains(type.identifier)
        case .copyAllExceptLocation: return metadataCopyTypeIdentifiers.contains(type.identifier)
        case .stripAll: return false
        }
    }

    /// The input's bytes, or with metadata to change, a lossless rewrite of it.
    func copy(_ imageSource: CGImageSource, index: Int, to url: URL, type: UTType) throws {
        let overlay = try overlayMetadata()

        guard source.options.metadata != .copyAll || overlay != nil else {
            try FileManager.default.copyItem(at: source.input, to: url)
            return
        }

        let metadata = CGImageSourceCopyMetadataAtIndex(imageSource, index, nil) ?? CGImageMetadataCreateMutable()
        try merge(metadata, overlay: overlay, from: source.input, into: url, type: type)
    }
}
