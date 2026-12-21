// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes a decoded, upright image to a file with its capture metadata, sized, colored and placed as
/// ``ImageFormatConverter`` does a file it converts.
public struct StillImageWriter: Sendable {
    public let image: CGImage
    public let metadata: StillImageMetadata
    public let output: URL

    /// ``ImageConversionOptions/keepsInputType`` is ignored, since there is no input file.
    public let options: ImageConversionOptions

    public let formats: ImageConversionFormats

    /// The file whose Finder tags the output takes, unless the options strip all metadata.
    public let finderTagsSource: URL?

    public init(
        image: CGImage,
        metadata: StillImageMetadata,
        output: URL,
        options: ImageConversionOptions,
        formats: ImageConversionFormats = ImageConversionFormats(),
        finderTagsSource: URL? = nil
    ) {
        self.image = image
        self.metadata = metadata
        self.output = output
        self.options = options
        self.formats = formats
        self.finderTagsSource = finderTagsSource
    }

    /// Returns the URL written, which a `.unique` conflict renames.
    @concurrent public func write() async throws -> URL {
        try Task.checkCancellation()

        guard let type = UTType(options.format), formats.canWrite(type) else {
            throw ImageConversionError.unwritableType(options.format)
        }

        return try await ImageFilePlacement.place(
            at: output,
            conflictScheme: options.conflictScheme,
            finderTagsSource: options.metadata.copiesFinderTags ? finderTagsSource : nil
        ) { url in
            try write(to: url, type: type)
        }
    }

    private func write(to url: URL, type: UTType) throws {
        let size = options.sizeLimit?.limitedSize(width: image.width, height: image.height).map {
            ImageFormatConverter.PixelSize(width: $0.width, height: $0.height)
        }
        let written = size ?? ImageFormatConverter.PixelSize(width: image.width, height: image.height)

        if let encoder = formats.encoder(for: type) {
            try encode(to: url, encoder: encoder, size: size, written: written)
        } else {
            try addToDestination(at: url, type: type, size: size)
        }

        try ImageFormatConverter.verify(url, displays: written, tolerance: 0)
    }

    private func encode(
        to url: URL,
        encoder: any ImageFileEncoder,
        size: ImageFormatConverter.PixelSize?,
        written: ImageFormatConverter.PixelSize
    ) throws {
        if let maxPixelSize = encoder.maxPixelSize, max(written.width, written.height) > maxPixelSize {
            throw ImageConversionError.exceedsMaxPixelSize(encoder.type.identifier, maxPixelSize)
        }

        let rendered = try renderedImage(size: size, type: encoder.type, keepsGray: false)

        let blocks = try ImageFormatConverter.encoderMetadata(
            metadata.imageMetadata(scheme: options.metadata),
            size: written,
            resolution: options.resolution,
            type: encoder.type,
            excludesLocation: options.metadata == .copyAllExceptLocation
        ) {
            ImageFormatConverter.setColorSpace($0, written: ImageFileEncoderInput.encodedColorSpace(of: rendered), source: image.colorSpace)
        }

        let data = try encoder.encode(
            ImageFileEncoderInput(image: rendered, quality: options.quality, exif: blocks.exif, xmp: blocks.xmp)
        )

        try data.write(to: url)
    }

    private func addToDestination(at url: URL, type: UTType, size: ImageFormatConverter.PixelSize?) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageConversionError.unwritableType(type.identifier)
        }

        var options = options

        if !formats.carriesResolution(type) {
            options.resolution = nil
        }

        try ImageFormatConverter.add(
            renderedImage(size: size, type: type, keepsGray: true), to: destination, type: type, options: options,
            sourceSpace: image.colorSpace
        ) {
            metadata.imageMetadata(scheme: options.metadata) ?? CGImageMetadataCreateMutable()
        }

        guard CGImageDestinationFinalize(destination) else { throw ImageConversionError.encodeFailed(type.identifier) }
    }

    /// ``image`` itself when it is already at the size and in the space to write.
    private func renderedImage(size: ImageFormatConverter.PixelSize?, type: UTType, keepsGray: Bool) throws -> CGImage {
        let model = image.colorSpace?.model

        guard let colorSpace = ImageFormatConverter.outputColorSpace(
            source: image.colorSpace,
            isRGBOrGray: model == .rgb || model == .monochrome,
            target: formats.carriesColorProfile(type) ? options.colorProfile.colorSpace : nil,
            keepsGray: keepsGray
        ) else { throw ImageConversionError.renderFailed }

        if size == nil, let own = image.colorSpace, CFEqual(own, colorSpace) {
            return image
        }

        guard let format = ImageFileWriting.fileFormat(
            model: colorSpace.model,
            sixteenBit: image.bitsPerComponent > 8,
            alpha: ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        ) else { throw ImageConversionError.renderFailed }

        var output = CIImage(cgImage: image)
        var bounds = output.extent

        if let size {
            guard let scaled = ImageFormatConverter.scaled(output, to: size) else { throw ImageConversionError.renderFailed }
            (output, bounds) = scaled
        }

        guard let rendered = ImageFormatConverter.context.createCGImage(
            output, from: bounds, format: format, colorSpace: colorSpace, deferred: false
        ) else { throw ImageConversionError.renderFailed }

        return rendered
    }
}
