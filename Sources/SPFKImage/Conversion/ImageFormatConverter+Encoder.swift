// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ImageFormatConverter {
    /// Renders upright at `size`, in `target` when given, and writes what `encoder` makes of it, with the scheme's
    /// metadata stating the space encoded.
    func encode(
        _ imageSource: CGImageSource,
        index: Int,
        properties: [String: Any],
        preview: CGImage?,
        develops: Bool,
        to url: URL,
        encoder: any ImageFileEncoder,
        size: PixelSize?,
        target: CGColorSpace?
    ) throws {
        let (image, sourceSpace) = try renderedImage(
            imageSource, index: index, properties: properties, preview: preview, develops: develops, size: size, target: target, keepsGray: false
        )

        let metadata = try Self.encoderMetadata(
            imageSource,
            index: index,
            scheme: source.options.metadata,
            size: PixelSize(width: image.width, height: image.height),
            resolution: source.options.resolution,
            type: encoder.type,
            overlay: overlayMetadata()
        ) { metadata in
            Self.setColorSpace(metadata, written: ImageFileEncoderInput.encodedColorSpace(of: image), source: sourceSpace)
            remapRegions(metadata, properties: properties, written: PixelSize(width: image.width, height: image.height))
        }

        let data = try encoder.encode(
            ImageFileEncoderInput(image: image, quality: source.options.quality, exif: metadata.exif, xmp: metadata.xmp)
        )

        try data.write(to: url)
    }

    /// The source's metadata with `overlay` laid over it, as an EXIF block and an XMP packet, stating
    /// orientation 1, `size` and any `resolution`, after `fit`. Under Strip All, only the resolution.
    static func encoderMetadata(
        _ imageSource: CGImageSource,
        index: Int,
        scheme: ImageMetadataCopyScheme,
        size: PixelSize,
        resolution: Double? = nil,
        type: UTType,
        overlay: CGImageMetadata? = nil,
        fit: (CGMutableImageMetadata) -> Void = { _ in }
    ) throws -> (exif: Data?, xmp: Data?) {
        // A source holding no metadata still gains the written size and color space.
        let metadata = scheme == .stripAll
            ? nil : copiedMetadata(imageSource, index: index, overlay: overlay) ?? CGImageMetadataCreateMutable()

        return try encoderMetadata(
            metadata, size: size, resolution: resolution, type: type, excludesLocation: scheme == .copyAllExceptLocation, fit: fit
        )
    }

    /// `metadata` as an EXIF block and an XMP packet, stating orientation 1, `size` and any `resolution`, after
    /// `fit`. With nil `metadata`, only the resolution.
    static func encoderMetadata(
        _ metadata: CGMutableImageMetadata?,
        size: PixelSize,
        resolution: Double?,
        type: UTType,
        excludesLocation: Bool,
        fit: (CGMutableImageMetadata) -> Void
    ) throws -> (exif: Data?, xmp: Data?) {
        guard let metadata else {
            // The resolution asked for is all that is written.
            guard let resolution else { return (nil, nil) }

            let metadata = CGImageMetadataCreateMutable()
            setResolution(metadata, resolution)
            return try (exifBlock(metadata, type: type), nil)
        }

        let values: [(dictionary: CFString, key: CFString, value: Int)] = [
            (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, 1),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifPixelXDimension, size.width),
            (kCGImagePropertyExifDictionary, kCGImagePropertyExifPixelYDimension, size.height),
        ]

        for item in values {
            guard CGImageMetadataSetValueMatchingImageProperty(metadata, item.dictionary, item.key, item.value as CFNumber) else {
                throw ImageConversionError.encodeFailed(type.identifier)
            }
        }

        setResolution(metadata, resolution)

        if excludesLocation {
            removeLocation(from: metadata)
        }

        fit(metadata)

        guard let xmp = CGImageMetadataCreateXMPData(metadata, nil) as Data? else {
            throw ImageConversionError.encodeFailed(type.identifier)
        }

        return try (exifBlock(metadata, type: type), xmp)
    }

    /// Removes the GPS tags: ImageIO keeps them in `exif`, and an XMP packet may carry some in `exifEX`.
    static func removeLocation(from metadata: CGMutableImageMetadata) {
        var paths: [CFString] = []

        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, tag in
            if cameraPrefixes.contains(CGImageMetadataTagCopyPrefix(tag) as String? ?? ""),
               (CGImageMetadataTagCopyName(tag) as String?)?.hasPrefix("GPS") == true
            {
                paths.append(path)
            }

            return true
        }

        for path in paths {
            CGImageMetadataRemoveTagWithPath(metadata, nil, path)
        }
    }

    /// The EXIF block ImageIO writes into a JPEG carrying `metadata`, or `nil` when `metadata` holds no EXIF field.
    ///
    /// Rewrites a placeholder losslessly: encoding the placeholder with `metadata` would state its own pixel size.
    static func exifBlock(_ metadata: CGImageMetadata, type: UTType) throws -> Data? {
        let jpeg = NSMutableData()

        guard let placeholder = CGImageSourceCreateWithData(placeholderJPEG as CFData, nil),
              let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ImageConversionError.encodeFailed(type.identifier) }

        let options: [CFString: Any] = [kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: false]

        guard CGImageDestinationCopyImageSource(destination, placeholder, options as CFDictionary, nil) else {
            throw ImageConversionError.encodeFailed(type.identifier)
        }

        return exifPayload(ofJPEG: jpeg as Data)
    }

    /// The TIFF structure after `Exif\0\0` in the first APP1 segment holding one, before the scan starts.
    static func exifPayload(ofJPEG data: Data) -> Data? {
        let bytes = [UInt8](data)
        let exifHeader: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0]

        guard bytes.starts(with: [0xFF, 0xD8]) else { return nil }

        var offset = 2

        while offset + 4 <= bytes.count, bytes[offset] == 0xFF {
            let marker = bytes[offset + 1]
            let end = offset + 2 + (Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]))

            guard marker != 0xDA, end <= bytes.count else { return nil }

            let payload = offset + 4

            if marker == 0xE1, end - payload > exifHeader.count, Array(bytes[payload ..< payload + exifHeader.count]) == exifHeader {
                return Data(bytes[(payload + exifHeader.count) ..< end])
            }

            offset = end
        }

        return nil
    }

    /// A 1×1 JPEG with no metadata.
    static let placeholderJPEG: Data = {
        let data = NSMutableData()

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ),
              let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return Data() }

        CGImageDestinationAddImage(destination, image, nil)

        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }()
}
