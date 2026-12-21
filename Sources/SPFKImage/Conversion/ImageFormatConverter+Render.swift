// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import SPFKBase
import UniformTypeIdentifiers

extension ImageFormatConverter {
    /// Decodes upright, applies the source's crop, adjustments and orientation at full size and scales to `size`,
    /// in the space ``outputColorSpace(source:isRGBOrGray:target:keepsGray:)`` picks. With `develops`, the RAW is
    /// developed through ``RAWDevelop`` before the crop. Returns the source's decoded space beside the image.
    ///
    /// - Parameter preview: stored pixels that stand in for the image, which is then never developed.
    /// - Parameter develops: ``developsRAW(_:preview:)``.
    /// - Parameter target: the space to write, nil for the source's own.
    func renderedImage(
        _ imageSource: CGImageSource,
        index: Int,
        properties: [String: Any],
        preview: CGImage?,
        develops: Bool,
        size: PixelSize?,
        target: CGColorSpace?,
        keepsGray: Bool
    ) throws -> (image: CGImage, sourceSpace: CGColorSpace?) {
        let upright = if let preview {
            source.inputOrientation(properties).apply(to: CIImage(cgImage: preview))
        } else if let fileOrientation = source.fileOrientation {
            fileOrientation.apply(to: CIImage(cgImageSource: imageSource, index: index, options: nil))
        } else {
            CIImage(cgImageSource: imageSource, index: index, options: [.applyOrientationProperty: true])
        }
        let adjusted: CIImage
        let developOptions = RAWDevelop.Options(orientation: source.fileOrientation)

        if develops {
            // The develop reads the file's main image. Its output is upright with `upright`'s extent.
            let developed: RAWDevelop.Developed
            let adjustments = source.adjustments ?? ImageAdjustmentDescription()

            do {
                do {
                    developed = try RAWDevelop.develop(
                        contentsOf: source.input,
                        adjustments: adjustments,
                        decoderVersion: source.rawDecoderVersion,
                        options: developOptions
                    )
                } catch let RAWDevelopError.unsupportedDecoderVersion(version) {
                    Log.error(
                        "\(source.input.lastPathComponent) was adjusted with RAW decoder version \(version), which this Mac does not offer; using the default"
                    )
                    developed = try RAWDevelop.develop(contentsOf: source.input, adjustments: adjustments, options: developOptions)
                }
            } catch {
                Log.error("RAW develop failed for \(source.input.lastPathComponent): \(error)")
                throw ImageConversionError.renderFailed
            }

            adjusted = ImageAdjustmentRenderer.apply(developed.remaining, to: source.crop.apply(to: developed.image))
        } else {
            let cropped = source.crop.apply(to: upright)
            adjusted = source.adjustments.map { ImageAdjustmentRenderer.apply($0, to: cropped) } ?? cropped
        }

        let decoded = source.orientation.apply(to: adjusted)

        // Core Image reports a CMYK source as RGB, so ImageIO's color model decides whose space is kept.
        guard let colorSpace = Self.outputColorSpace(
            source: upright.colorSpace,
            isRGBOrGray: ImageFileWriting.isRGBOrGray(colorModel: properties[kCGImagePropertyColorModel as String] as? String),
            target: target,
            keepsGray: keepsGray
        ),
            let format = ImageFileWriting.fileFormat(
                  model: colorSpace.model,
                  sixteenBit: (properties[kCGImagePropertyDepth as String] as? Int ?? 8) > 8,
                  alpha: properties[kCGImagePropertyHasAlpha as String] as? Bool ?? false
              )
        else { throw ImageConversionError.renderFailed }

        var image = decoded
        var bounds = decoded.extent

        if let size {
            guard let scaled = Self.scaled(decoded, to: size) else { throw ImageConversionError.renderFailed }
            (image, bounds) = scaled
        }

        guard let cgImage = Self.context.createCGImage(image, from: bounds, format: format, colorSpace: colorSpace, deferred: false) else {
            throw ImageConversionError.renderFailed
        }

        return (cgImage, upright.colorSpace)
    }

    /// `image` resampled with Lanczos to `size`, and the bounds to render it from. `image` must have a finite extent.
    static func scaled(_ image: CIImage, to size: PixelSize) -> (image: CIImage, bounds: CGRect)? {
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image
        filter.scale = Float(Double(size.height) / image.extent.height)
        filter.aspectRatio = Float((Double(size.width) / image.extent.width) / (Double(size.height) / image.extent.height))

        guard let scaled = filter.outputImage else { return nil }

        return (scaled, CGRect(origin: scaled.extent.origin, size: CGSize(width: size.width, height: size.height)))
    }

    /// Writes ``renderedImage(_:index:properties:preview:develops:size:target:keepsGray:)`` with orientation 1, the scheme's
    /// metadata stating the space written, and each gain map turned to match.
    func render(
        _ imageSource: CGImageSource,
        index: Int,
        properties: [String: Any],
        preview: CGImage?,
        develops: Bool,
        to url: URL,
        type: UTType,
        size: PixelSize?,
        target: CGColorSpace?
    ) throws {
        let (cgImage, sourceSpace) = try renderedImage(
            imageSource, index: index, properties: properties, preview: preview, develops: develops, size: size, target: target, keepsGray: true
        )

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageConversionError.unwritableType(type.identifier)
        }

        try Self.add(
            cgImage, to: destination, type: type, options: source.options, sourceSpace: sourceSpace,
            headroom: Self.headroomProperties(properties)
        ) {
            let metadata = try Self.copiedMetadata(imageSource, index: index, overlay: overlayMetadata()) ?? CGImageMetadataCreateMutable()
            fitMetadata(metadata, properties: properties, written: PixelSize(width: cgImage.width, height: cgImage.height))
            return metadata
        }

        if Self.gainMapTypeIdentifiers.contains(type.identifier) {
            Self.addGainMaps(
                from: imageSource,
                index: index,
                before: source.inputOrientation(properties),
                crop: source.crop,
                orientation: source.orientation,
                to: destination
            )
        }

        guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodeFailed(type.identifier) }
    }

    /// Adds an upright `image` to `destination` with orientation 1, the quality and resolution of `conversion`, and
    /// what its metadata scheme keeps of `metadata`, which is asked for only when some is written.
    ///
    /// - Parameter sourceSpace: the space the pixels were decoded in, before any conversion.
    /// - Parameter headroom: ``headroomProperties(_:)``, kept under Strip All.
    static func add(
        _ image: CGImage,
        to destination: CGImageDestination,
        type: UTType,
        options conversion: ImageConversionOptions,
        sourceSpace: CGColorSpace?,
        headroom: [CFString: Any] = [:],
        metadata: () throws -> CGMutableImageMetadata
    ) rethrows {
        var options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: conversion.quality,
            kCGImagePropertyOrientation: 1,
        ]
        options.merge(resolutionProperties(conversion.resolution)) { $1 }

        if !carriesMetadata(type) {
            // A type that keeps no metadata can refuse the image when metadata comes with it, as HEIF sequences do.
            CGImageDestinationAddImageAndMetadata(destination, image, nil, options as CFDictionary)
        } else if conversion.metadata == .stripAll {
            // Properties rather than metadata, which cannot name Apple's headroom keys alone.
            options.merge(headroom) { $1 }

            if let value = exifColorSpace(for: image.colorSpace) {
                options[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifColorSpace: value]
            }

            CGImageDestinationAddImage(destination, image, options as CFDictionary)
        } else {
            let metadata = try metadata()

            CGImageMetadataSetValueMatchingImageProperty(
                metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, 1 as CFNumber
            )
            setColorSpace(metadata, written: image.colorSpace, source: sourceSpace)
            setResolution(metadata, conversion.resolution)

            if conversion.metadata == .copyAllExceptLocation {
                options[kCGImageMetadataShouldExcludeGPS] = true

                // The exclusion leaves a GPS field in the `exifEX` namespace.
                removeLocation(from: metadata)
            }

            CGImageDestinationAddImageAndMetadata(destination, image, metadata, options as CFDictionary)
        }
    }

    /// The written size in EXIF when it differs from the source's displayed size, and the face regions moved
    /// with the pixels whenever they were turned or cropped.
    func fitMetadata(_ metadata: CGMutableImageMetadata, properties: [String: Any], written: PixelSize) {
        guard let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int
        else { return }

        let before = source.inputOrientation(properties)
        let displayed = Self.displayedSize(width: width, height: height, orientation: source.displayedOrientation(fileOrientation: before.rawValue))

        if written != displayed {
            Self.setPixelDimensions(metadata, width: written.width, height: written.height)
        }

        remapRegions(metadata, properties: properties, written: written)
    }

    /// The face regions moved with pixels that were drawn upright from a tagged file, cropped or turned.
    func remapRegions(_ metadata: CGMutableImageMetadata, properties: [String: Any], written: PixelSize) {
        let before = source.inputOrientation(properties)

        guard let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              !before.isIdentity || !source.crop.isIdentity || !source.orientation.isIdentity
        else { return }

        Self.remapRegions(
            metadata, storedWidth: width, storedHeight: height, before: before, crop: source.crop, after: source.orientation,
            writtenWidth: written.width, writtenHeight: written.height
        )
    }
}
