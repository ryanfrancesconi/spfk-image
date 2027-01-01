// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import SPFKFileSystem
import UniformTypeIdentifiers

/// What ``ImageFormatConverter`` writes for each file.
public struct ImageConversionOptions: Codable, Hashable, Sendable {
    /// The output's type identifier. ``ImageConversionFormats/outputTypes`` lists those offered.
    public var format: String

    /// Encode quality from 0 to 1, for the types ``ImageConversionFormats/usesQuality(_:)`` accepts.
    public var quality: Double {
        didSet { quality = Self.sanitized(quality: quality) }
    }

    /// The size each file is reduced to, or `nil` for the source's own size.
    public var sizeLimit: ImageSizeLimit? {
        didSet { sizeLimit = ImageSizeLimit.sanitized(sizeLimit) }
    }

    /// Pixels per inch written into each output, or `nil` for the source's own. Within ``resolutionRange``.
    public var resolution: Double? {
        didSet { resolution = Self.sanitized(resolution: resolution) }
    }

    public static let resolutionRange: ClosedRange<Double> = 1 ... 10000

    public var conflictScheme: FileConflictScheme

    public var metadata: ImageMetadataCopyScheme

    /// Ignored for a type ``ImageConversionFormats/carriesColorProfile(_:)`` rejects.
    public var colorProfile: ImageColorProfile

    /// Writes each file in its own type, read from its content, in place of ``format``.
    public var keepsInputType: Bool

    public init(
        format: String = UTType.jpeg.identifier,
        quality: Double = ImageAdjustmentRenderer.defaultFileQuality,
        sizeLimit: ImageSizeLimit? = nil,
        resolution: Double? = nil,
        conflictScheme: FileConflictScheme = .overwrite,
        metadata: ImageMetadataCopyScheme = .copyAll,
        colorProfile: ImageColorProfile = .keep,
        keepsInputType: Bool = false
    ) {
        self.format = format
        self.quality = Self.sanitized(quality: quality)
        self.sizeLimit = ImageSizeLimit.sanitized(sizeLimit)
        self.resolution = Self.sanitized(resolution: resolution)
        self.conflictScheme = conflictScheme
        self.metadata = metadata
        self.colorProfile = colorProfile
        self.keepsInputType = keepsInputType
    }

    private enum CodingKeys: String, CodingKey {
        case format
        case quality
        case sizeLimit
        case resolution
        case conflictScheme
        case metadata
        case colorProfile
        case keepsInputType
    }

    /// Read only: options saved before ``sizeLimit`` held a long edge.
    private enum LegacyCodingKeys: String, CodingKey {
        case maxPixelSize
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ImageConversionOptions()
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let sizeLimit = try container.decodeIfPresent(ImageSizeLimit.self, forKey: .sizeLimit)
            ?? legacy.decodeIfPresent(Int.self, forKey: .maxPixelSize).map { ImageSizeLimit.longEdge(pixels: $0) }

        try self.init(
            format: container.decodeIfPresent(String.self, forKey: .format) ?? defaults.format,
            quality: container.decodeIfPresent(Double.self, forKey: .quality) ?? defaults.quality,
            sizeLimit: sizeLimit,
            resolution: container.decodeIfPresent(Double.self, forKey: .resolution),
            conflictScheme: container.decodeIfPresent(FileConflictScheme.self, forKey: .conflictScheme) ?? defaults.conflictScheme,
            metadata: container.decodeIfPresent(ImageMetadataCopyScheme.self, forKey: .metadata) ?? defaults.metadata,
            colorProfile: container.decodeIfPresent(ImageColorProfile.self, forKey: .colorProfile) ?? defaults.colorProfile,
            keepsInputType: container.decodeIfPresent(Bool.self, forKey: .keepsInputType) ?? defaults.keepsInputType
        )
    }

    private static func sanitized(quality: Double) -> Double {
        guard quality.isFinite else { return ImageAdjustmentRenderer.defaultFileQuality }
        return min(1, max(0, quality))
    }

    /// `resolution`, or nil when it is outside ``resolutionRange``.
    public static func sanitized(resolution: Double?) -> Double? {
        guard let resolution, resolution.isFinite, resolutionRange.contains(resolution) else { return nil }
        return resolution
    }
}
