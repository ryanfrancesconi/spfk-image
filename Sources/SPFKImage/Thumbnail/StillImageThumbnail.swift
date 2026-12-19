// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKVisualBase

/// Downscaled decodes of still images: ImageIO for raster formats, `SVGImage` for SVG and
/// PDF-compatible Illustrator files.
///
/// Security-scoped access is the caller's.
public enum StillImageThumbnail {
    /// Decodes `url` with its long edge at most `maxPixelSize`, orientation applied.
    ///
    /// - Parameters:
    ///   - allowsEmbeddedThumbnail: lets ImageIO answer from a thumbnail stored in the file, which it
    ///     returns at its own size whatever `maxPixelSize` asks for. A RAW that does not decode answers
    ///     from its embedded preview either way.
    ///   - fileOrientation: the orientation the file displays with when it is not its own tag. Ignored
    ///     for a vector file.
    public static func make(
        url: URL,
        maxPixelSize: Int,
        allowsEmbeddedThumbnail: Bool,
        fileOrientation: OrientationEdit? = nil
    ) -> CGImage? {
        #if os(macOS)
            if rendersThroughNSImage(url) {
                return SVGImage.render(url: url, maxPixelSize: maxPixelSize)
            }
        #endif

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(
            of: source, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: allowsEmbeddedThumbnail, fileOrientation: fileOrientation
        )
    }

    /// ``make(url:maxPixelSize:allowsEmbeddedThumbnail:fileOrientation:)`` for async code.
    ///
    /// A RAW decode blocks its thread on work needing a cooperative thread, so it runs under a
    /// `limiter` slot; anything else decodes inline.
    ///
    /// - Parameter limiter: background work passes one of its own, leaving the shared slots to
    ///   what is on screen.
    @concurrent public static func admitted(
        url: URL,
        maxPixelSize: Int,
        allowsEmbeddedThumbnail: Bool,
        fileOrientation: OrientationEdit? = nil,
        limiter: BlockingCallLimiter = .shared
    ) async -> CGImage? {
        #if os(macOS)
            if rendersThroughNSImage(url) {
                return SVGImage.render(url: url, maxPixelSize: maxPixelSize)
            }
        #endif

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }

        guard RAWDevelop.isRAW(source) else {
            return autoreleasepool {
                thumbnail(
                    of: source, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: allowsEmbeddedThumbnail,
                    fileOrientation: fileOrientation
                )
            }
        }

        // A CGImageSource is not Sendable, so the body opens its own.
        return await limiter.run {
            autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return thumbnail(
                    of: source, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: allowsEmbeddedThumbnail,
                    fileOrientation: fileOrientation
                )
            }
        }
    }

    private static func thumbnail(
        of source: CGImageSource,
        maxPixelSize: Int,
        allowsEmbeddedThumbnail: Bool,
        fileOrientation: OrientationEdit?
    ) -> CGImage? {
        let sourceOption = allowsEmbeddedThumbnail && hasEmbeddedThumbnail(source) != false
            ? kCGImageSourceCreateThumbnailFromImageIfAbsent
            : kCGImageSourceCreateThumbnailFromImageAlways

        let options: [CFString: Any] = [
            sourceOption: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: fileOrientation == nil,
        ]

        let isRAW = RAWDevelop.isRAW(source)

        if isRAW, sourceOption == kCGImageSourceCreateThumbnailFromImageIfAbsent {
            return orientedIfNeeded(
                embeddedPreview(of: source, maxPixelSize: maxPixelSize, appliesOrientationTag: fileOrientation == nil),
                by: fileOrientation
            )
        }

        // A RAW that does not decode, for want of a decoder or from damage, still shows its embedded preview.
        let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? (sourceOption == kCGImageSourceCreateThumbnailFromImageAlways && isRAW
                ? embeddedPreview(of: source, maxPixelSize: maxPixelSize, appliesOrientationTag: fileOrientation == nil)
                : nil)

        return orientedIfNeeded(decoded, by: fileOrientation)
    }

    private static func orientedIfNeeded(_ image: CGImage?, by fileOrientation: OrientationEdit?) -> CGImage? {
        guard let image else { return nil }
        guard let fileOrientation, !fileOrientation.isIdentity else { return image }

        return oriented(image, by: fileOrientation)
    }

    /// The smallest size ``embeddedPreview(of:maxPixelSize:appliesOrientationTag:)`` asks ImageIO for.
    /// At 160 px and below ImageIO answers with the camera's thumbnail, which some cameras store
    /// letterboxed (the Nikon ZR's 160x120 holds a 3:2 picture); 161 already gives the preview.
    static let embeddedPreviewFloor = 256

    /// The file's embedded preview, its long edge at most `maxPixelSize`. Stored pixels keep their
    /// layout unless `appliesOrientationTag`.
    static func embeddedPreview(of source: CGImageSource, maxPixelSize: Int, appliesOrientationTag: Bool) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, embeddedPreviewFloor),
            kCGImageSourceCreateThumbnailWithTransform: appliesOrientationTag,
        ]

        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        let longEdge = max(image.width, image.height)
        guard longEdge > maxPixelSize, maxPixelSize > 0 else { return image }

        // The short side truncates, as ImageIO's own.
        let short = max(1, (Double(min(image.width, image.height) * maxPixelSize) / Double(longEdge)).rounded(.down))
        let size = image.width >= image.height
            ? CGSize(width: Double(maxPixelSize), height: short)
            : CGSize(width: short, height: Double(maxPixelSize))
        return image.scaled(to: size)
    }

    /// Whether the file stores a thumbnail for its first image, read from the container without
    /// decoding; `nil` when the container does not list its images, as JPEG, PNG and TIFF do not.
    ///
    /// Asked for an absent embedded thumbnail, ImageIO logs errors before decoding the image. A RAW
    /// always answers `nil`: its reader can list no thumbnail for a preview it still uses.
    static func hasEmbeddedThumbnail(_ source: CGImageSource) -> Bool? {
        guard !RAWDevelop.isRAW(source),
              let properties = CGImageSourceCopyProperties(source, nil) as? [String: Any],
              let contents = properties["{FileContents}"] as? [String: Any],
              let images = contents["Images"] as? [[String: Any]],
              let first = images.first
        else { return nil }

        let thumbnails = first["ThumbnailImages"] as? [[String: Any]] ?? []
        return !thumbnails.isEmpty
    }

    private static let orientingContext = CIContext(options: [.cacheIntermediates: false])

    /// `image`, decoded as stored, turned by `orientation` in its own color space when that is RGB.
    private static func oriented(_ image: CGImage, by orientation: OrientationEdit) -> CGImage? {
        let turned = orientation.apply(to: CIImage(cgImage: image))
        let colorSpace = ImageAdjustmentRenderer.renderColorSpace(for: image)
        let format: CIFormat = image.bitsPerComponent > 8 ? .RGBA16 : .RGBA8

        return orientingContext.createCGImage(turned, from: turned.extent, format: format, colorSpace: colorSpace, deferred: false)
    }

    /// The stored pixel dimensions, before orientation; for a vector file, the document's size in
    /// its own units. A RAW whose image ImageIO cannot size reports its embedded preview's size. `nil`
    /// when they cannot be read.
    public static func sourceSize(of url: URL) -> CGSize? {
        #if os(macOS)
            if rendersThroughNSImage(url) {
                return SVGImage.intrinsicSize(of: url)
            }
        #endif

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }

        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
           let height = properties[kCGImagePropertyPixelHeight] as? CGFloat {
            return CGSize(width: width, height: height)
        }

        return rawPreviewSize(of: source)
    }

    /// A RAW's full embedded preview size, stored layout: the camera's cropped image, which the
    /// `{raw}` `SensorSize` overstates. Decodes the preview, so ask only when the pixel keys are absent.
    public static func rawPreviewSize(of source: CGImageSource) -> CGSize? {
        guard RAWDevelop.isRAW(source),
              let preview = embeddedPreview(of: source, maxPixelSize: Int(Int32.max), appliesOrientationTag: false)
        else { return nil }

        return CGSize(width: preview.width, height: preview.height)
    }

    /// Whether `url` renders sharply at any size, so a decode need not stop at its source size.
    public static func isResolutionIndependent(_ url: URL) -> Bool {
        #if os(macOS)
            rendersThroughNSImage(url)
        #else
            false
        #endif
    }

    /// Whether `url`'s extension names a vector file, judged from its name alone: no file is read.
    /// An Illustrator file may still fail ``isResolutionIndependent(_:)``, which opens it.
    public static func hasResolutionIndependentExtension(_ url: URL) -> Bool {
        #if os(macOS)
            SVGImage.isSVG(url) || IllustratorImage.hasIllustratorExtension(url)
        #else
            false
        #endif
    }

    #if os(macOS)
        private static func rendersThroughNSImage(_ url: URL) -> Bool {
            SVGImage.isSVG(url) || IllustratorImage.isPDFCompatible(url)
        }
    #endif
}
