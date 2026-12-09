// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ImageFormatConverter {
    /// How many files to convert at once when writing `type`, where it differs from the batch default.
    ///
    /// Both are 4 on an M1 Max, 1,000 photos: HEIC took 41 s at 4 and 45 s at 8; JPEG XL took 40 s at
    /// either while its peak memory rose from 3.8 GB to 5.6 GB. JPEG kept scaling to 8.
    public static func preferredBatchSize(writing type: UTType) -> Int? {
        switch type.identifier {
        case UTType.heic.identifier, "public.jpeg-xl": 4
        default: nil
        }
    }

    /// Every type identifier ImageIO can write on this system.
    public static let writableTypeIdentifiers: Set<String> =
        Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    /// Every type identifier ImageIO can read on this system.
    public static let readableTypeIdentifiers: Set<String> =
        Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// Every image type ImageIO writes except GPU textures and icons, unordered. ``ImageConversionFormats`` offers
    /// them.
    static let imageIOOutputTypes: [UTType] = writableTypeIdentifiers
        .compactMap { UTType($0) }
        .filter {
            $0.conforms(to: .image) && $0.preferredFilenameExtension != nil
                && !nonPhotoTypeIdentifiers.contains($0.identifier)
        }

    /// Whether ImageIO honors ``ImageConversionOptions/quality`` when writing `type`.
    static func usesQuality(_ type: UTType) -> Bool {
        lossyTypeIdentifiers.contains(type.identifier)
    }

    /// Whether ImageIO keeps the source's EXIF, GPS and XMP when writing `type`. `false` for a type not known to.
    static func carriesMetadata(_ type: UTType) -> Bool {
        metadataTypeIdentifiers.contains(type.identifier)
    }

    /// Whether ImageIO keeps a Display P3 or Adobe RGB profile written into `type`.
    static func carriesColorProfile(_ type: UTType) -> Bool {
        profileTypeIdentifiers.contains(type.identifier)
    }

    /// Whether ImageIO keeps a resolution written into `type`.
    static func carriesResolution(_ type: UTType) -> Bool {
        resolutionTypeIdentifiers.contains(type.identifier)
    }

    static let avifIdentifier = "public.avif"

    static let nonPhotoTypeIdentifiers: Set<String> = [
        // GPU textures
        "com.apple.atx", "com.microsoft.dds", "org.khronos.astc", "org.khronos.ktx", "org.khronos.ktx2", "public.pvr",
        // Icons
        "com.apple.icns", "com.microsoft.ico",
    ]

    static let lossyTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, "public.heics", avifIdentifier, "public.jpeg-2000",
    ]

    static let metadataTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, avifIdentifier, UTType.png.identifier,
        UTType.tiff.identifier, UTType.gif.identifier, "com.adobe.photoshop-image",
    ]

    /// GIF, HEICS and PBM read back sRGB whatever was written, BMP and TGA no profile, OpenEXR a linear sRGB, and
    /// JPEG 2000 cannot hold Display P3.
    static let profileTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, avifIdentifier, UTType.png.identifier,
        UTType.tiff.identifier, "com.adobe.photoshop-image",
    ]

    /// GIF loses it when its metadata is stripped, and JPEG 2000 always states 72.
    static let resolutionTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, avifIdentifier, UTType.png.identifier,
        UTType.tiff.identifier, "com.adobe.photoshop-image", "com.microsoft.bmp",
    ]

    /// Types whose metadata ImageIO rewrites losslessly. A transcode keeps only a few XMP namespaces, so it
    /// keeps the rest only into these.
    ///
    /// The rewrite drops the EXIF time zone offsets from PSD, which keeps XMP no other way. TIFF rewraps instead.
    static let mergeTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier, "com.adobe.photoshop-image",
    ]

    /// Types that hold an HDR gain map.
    static let gainMapTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, avifIdentifier,
    ]
}
