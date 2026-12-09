// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import SPFKBase
import UniformTypeIdentifiers

/// Why ``ImageAdjustmentRenderer/renderFile(_:orientation:crop:sizeLimit:resolution:source:destination:quality:stage:)`` or
/// ``OrientationEdit/rewriteFile(source:destination:)`` wrote nothing.
public enum ImageAdjustmentRenderError: LocalizedError, Equatable, Sendable {
    /// The destination already exists. Nothing was written or removed.
    case destinationExists
    /// The source could not be opened as an image, or reports no pixel dimensions.
    case unreadable
    /// The source holds more than one image, and writing the change to the first alone would drop or
    /// mismatch the rest.
    case multipleImages
    /// The source is a spatial photo, whose stereo pair a render would drop.
    case spatialPhoto
    /// The source is neither RGB nor grayscale, for example CMYK or indexed color.
    case unsupportedColorModel
    case renderFailed
    /// ImageIO has no encoder for this type identifier.
    case unwritableType(String)
    case encodeFailed
    /// The written file's orientation or pixel dimensions differ from the source's.
    case readBackMismatch

    public var errorDescription: String? {
        switch self {
        case .destinationExists: "The file to write already exists."
        case .unreadable: "The file could not be read as an image."
        case .spatialPhoto:
            "Writing this change would re-encode the spatial photo and lose the image pair that makes it 3D. A turn that leaves it upright can still be saved."
        case .multipleImages: "The file holds more than one image, and the change could not be written to all of them."
        case .unsupportedColorModel: "The image's color model cannot be rendered."
        case .renderFailed: "The adjusted image could not be rendered."
        case let .unwritableType(type): "This Mac cannot write \(UTType(type)?.localizedDescription ?? type)."
        case .encodeFailed: "The adjusted image could not be encoded."
        case .readBackMismatch: "The written file does not match the original's orientation or size."
        }
    }
}
