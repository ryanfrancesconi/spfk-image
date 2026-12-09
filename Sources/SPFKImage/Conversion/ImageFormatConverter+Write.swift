// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ImageFormatConverter {
    enum Route: Equatable {
        /// The file itself, or a lossless rewrite of its metadata: nothing about the image changes.
        case copy
        /// `CGImageDestinationAddImageFromSource`: ImageIO re-encodes and carries the metadata itself.
        case transcode
        /// ImageIO's own decode, unrotated, written with the source's metadata and orientation tag.
        case rewrap
        /// Decoded upright and scaled through Core Image, then written with orientation 1.
        case render
    }

    struct PixelSize: Equatable {
        var width: Int
        var height: Int
    }

    static let context = CIContext()

    /// - Parameter sourceType: the input's type; nil never copies.
    /// - Parameter quality: a lossy type is copied only at full quality, where a re-encode can only lose.
    /// - Parameter setsResolution: copies only into ``resolutionCopyTypeIdentifiers``, which rewrite it losslessly.
    /// - Parameter keepsInputType: writing a resolution into a file in its own format copies it at any quality.
    static func route(
        to type: UTType,
        orientation: Int,
        colorModel: String?,
        resizes: Bool,
        resizeTranscodes: Bool,
        adjusts: Bool,
        convertsColor: Bool = false,
        setsResolution: Bool = false,
        keepsInputType: Bool = false,
        metadata: ImageMetadataCopyScheme,
        sourceType: String? = nil,
        quality: Double = ImageAdjustmentRenderer.defaultFileQuality,
        hasOverlay: Bool = false
    ) -> Route {
        // Only a decode can take the adjustments, or change the color space.
        if adjusts || convertsColor {
            return .render
        }

        // A transcode into JPEG or TIFF keeps CMYK as CMYK.
        if !ImageFileWriting.isRGBOrGray(colorModel: colorModel) {
            return .render
        }

        if sourceType == type.identifier, !resizes,
           copiesLosslessly(type, metadata: metadata, hasOverlay: hasOverlay, setsResolution: setsResolution),
           !usesQuality(type) || quality >= 1 || (setsResolution && keepsInputType)
        {
            return .copy
        }

        // AVIF drops the orientation tag, and refuses the metadata rewrite a transcode needs.
        if type.identifier == avifIdentifier {
            return .render
        }

        // GIF writes the orientation tag over pixels it has already rotated.
        if orientation != 1, type.identifier == UTType.gif.identifier {
            return .render
        }

        // A resize into JPEG strips EXIF and enlarges a smaller source; into PNG or TIFF it adds alpha. Into
        // HEIC it can miss a short side by a pixel.
        if resizes, type.identifier != UTType.heic.identifier || !resizeTranscodes {
            return .render
        }

        // Stripped into JPEG, a transcode from HEIC states 72 ppi whatever resolution it is given.
        if setsResolution, metadata == .stripAll, type.identifier == UTType.jpeg.identifier {
            return .render
        }

        guard metadata != .stripAll else { return .transcode }

        // Rewriting TIFF metadata loses the EXIF time zone offsets.
        if type.identifier == UTType.tiff.identifier {
            return .rewrap
        }

        if carriesMetadata(type), !mergeTypeIdentifiers.contains(type.identifier) {
            return .render
        }

        return .transcode
    }

    static func displayedSize(width: Int, height: Int, orientation: Int) -> PixelSize {
        (5 ... 8).contains(orientation)
            ? PixelSize(width: height, height: width)
            : PixelSize(width: width, height: height)
    }

    /// `size` scaled so its longest edge is `maxPixelSize`, or `nil` when it is already no longer.
    static func limitedSize(_ size: PixelSize, maxPixelSize: Int?) -> PixelSize? {
        let longest = max(size.width, size.height)
        guard let maxPixelSize, longest > maxPixelSize else { return nil }

        let scale = Double(maxPixelSize) / Double(longest)

        return PixelSize(
            width: max(1, Int((Double(size.width) * scale).rounded())),
            height: max(1, Int((Double(size.height) * scale).rounded()))
        )
    }

    func write(to url: URL, type: UTType) throws {
        guard let imageSource = CGImageSourceCreateWithURL(source.input as CFURL, nil),
              CGImageSourceGetType(imageSource) != nil
        else { throw ImageConversionError.unreadable(source.input) }

        let index = CGImageSourceGetPrimaryImageIndex(imageSource)

        guard var properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [String: Any] else {
            throw ImageConversionError.unreadable(source.input)
        }

        let preview = undevelopablePreview(imageSource)
        let develops = try developsRAW(imageSource, preview: preview)

        if let preview {
            properties[kCGImagePropertyPixelWidth as String] = preview.width
            properties[kCGImagePropertyPixelHeight as String] = preview.height
        }

        guard let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int
        else { throw ImageConversionError.unreadable(source.input) }

        let fileOrientation = source.inputOrientation(properties).rawValue
        let orientation = source.displayedOrientation(fileOrientation: fileOrientation)
        let displayed = source.displayedSize(width: width, height: height, fileOrientation: fileOrientation)
        let limited = source.options.sizeLimit?.limitedSize(width: displayed.width, height: displayed.height).map {
            PixelSize(width: $0.width, height: $0.height)
        }

        let target = formats.carriesColorProfile(type) ? source.options.colorProfile.colorSpace : nil

        if let encoder = formats.encoder(for: type) {
            let written = limited ?? displayed

            if let maxPixelSize = encoder.maxPixelSize, max(written.width, written.height) > maxPixelSize {
                throw ImageConversionError.exceedsMaxPixelSize(type.identifier, maxPixelSize)
            }

            try encode(
                imageSource, index: index, properties: properties, preview: preview, develops: develops, to: url, encoder: encoder,
                size: limited, target: target
            )
            try Self.verify(url, displays: written, tolerance: limited == nil ? 0 : 1)
            return
        }

        let adjusts = source.rendersEdits || preview != nil || develops

        func route(copies: Bool) -> Route {
            Self.route(
                to: type,
                orientation: orientation,
                colorModel: properties[kCGImagePropertyColorModel as String] as? String,
                resizes: limited != nil,
                resizeTranscodes: source.options.sizeLimit?.transcodesExactly ?? true,
                adjusts: adjusts,
                convertsColor: !adjusts && convertsColor(into: target, imageSource, index: index, properties: properties),
                setsResolution: source.options.resolution != nil,
                keepsInputType: source.options.keepsInputType,
                metadata: source.options.metadata,
                sourceType: copies ? CGImageSourceGetType(imageSource) as String? : nil,
                quality: source.options.quality,
                hasOverlay: source.overlayXMP != nil
            )
        }

        func render() throws {
            try self.render(
                imageSource, index: index, properties: properties, preview: preview, develops: develops, to: url, type: type,
                size: limited, target: target
            )
        }

        var chosen = route(copies: true)

        if chosen == .copy {
            do {
                try copy(imageSource, index: index, to: url, type: type)
            } catch ImageConversionError.encodeFailed {
                chosen = route(copies: false)
            }
        }

        switch chosen {
        case .copy:
            break

        case .transcode:
            do {
                // Only a limit the image exceeds: JPEG enlarges a smaller image to meet it.
                try transcode(
                    imageSource, index: index, properties: properties, to: url, type: type,
                    maxPixelSize: limited.map { max($0.width, $0.height) }
                )
            } catch ImageConversionError.encodeFailed {
                // ImageIO cannot transcode some pairs, HEIC into a HEIF sequence among them.
                try render()
            }

        case .rewrap:
            do {
                try rewrap(imageSource, index: index, properties: properties, to: url, type: type)
            } catch ImageConversionError.encodeFailed {
                try render()
            }

        case .render:
            try render()
        }

        try Self.verify(url, displays: limited ?? displayed, tolerance: limited == nil ? 0 : 1)
    }

    /// Whether the embedded preview stands in for the image: a RAW this Mac cannot develop, whatever pixel
    /// size ImageIO reports for it. `hasDecoder` is read only for a RAW.
    static func takesEmbeddedPreview(isRAW: Bool, hasDecoder: @autoclosure () -> Bool) -> Bool {
        isRAW && !hasDecoder()
    }

    /// The full embedded preview of a RAW this Mac has no decoder for, stored pixels as they lie, which
    /// stands in for the image.
    func undevelopablePreview(_ imageSource: CGImageSource) -> CGImage? {
        guard Self.takesEmbeddedPreview(
            isRAW: RAWDevelop.isRAW(imageSource),
            hasDecoder: RAWDevelop.hasDecoder(contentsOf: source.input)
        ) else { return nil }

        return StillImageThumbnail.embeddedPreview(of: imageSource, maxPixelSize: Int(Int32.max), appliesOrientationTag: false)
    }

    /// Whether a RAW input is developed through ``RAWDevelop`` rather than decoded by ImageIO: when the
    /// source needs the develop, or when the develop differs from the decode. `differsFromDecode` opens the
    /// file's develop, so it is read only when nothing else decides.
    static func developsRAW(isRAW: Bool, takesPreview: Bool, needsDevelop: Bool, differsFromDecode: @autoclosure () throws -> Bool) rethrows -> Bool {
        guard isRAW, !takesPreview else { return false }
        return try needsDevelop || differsFromDecode()
    }

    func developsRAW(_ imageSource: CGImageSource, preview: CGImage?) throws -> Bool {
        try Self.developsRAW(
            isRAW: RAWDevelop.isRAW(imageSource),
            takesPreview: preview != nil,
            needsDevelop: source.developsRAW,
            differsFromDecode: RAWDevelop.developsDifferentlyFromDecode(contentsOf: source.input)
        )
    }

    static func verify(_ url: URL, displays expected: PixelSize, tolerance: Int) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int
        else { throw ImageConversionError.readBackMismatch }

        let displayed = displayedSize(
            width: width,
            height: height,
            orientation: properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        )

        guard abs(displayed.width - expected.width) <= tolerance,
              abs(displayed.height - expected.height) <= tolerance
        else { throw ImageConversionError.readBackMismatch }
    }
}
