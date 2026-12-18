// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import CoreImage
import Foundation
import SPFKBase
import SPFKVisualBase

extension StillImageThumbnail {
    /// `url` developed through `recipe`, upright, in 8-bit sRGB, its long edge `maxPixelSize` or the
    /// image's own when smaller. Throws for a file that is not RAW or that the develop refuses.
    ///
    /// A RAW render blocks its thread on work needing a cooperative thread, so it runs under a
    /// ``BlockingCallLimiter/shared`` slot. A decoder version this system lacks develops with the default;
    /// a camera it has no decoder for renders every adjustment on the file's embedded preview.
    ///
    /// - Parameter fileOrientation: the orientation the file displays with when it is not its own tag.
    @concurrent public static func developed(
        url: URL,
        maxPixelSize: Int,
        recipe: StillThumbnailRecipe,
        fileOrientation: OrientationEdit? = nil
    ) async throws -> CGImage {
        try await BlockingCallLimiter.shared.run {
            try Task.checkCancellation()

            return try autoreleasepool {
                try render(url: url, maxPixelSize: maxPixelSize, recipe: recipe, fileOrientation: fileOrientation)
            }
        }
    }

    private static let developContext = CIContext(options: [.cacheIntermediates: false])

    private static func render(url: URL, maxPixelSize: Int, recipe: StillThumbnailRecipe, fileOrientation: OrientationEdit?) throws -> CGImage {
        guard maxPixelSize > 0 else { throw RAWDevelopError.developFailed }

        let image: CIImage

        do {
            let session = try developSession(url: url, decoderVersion: recipe.decoderVersion)

            let native = session.nativeSize
            let longSide = max(native.width, native.height)
            guard longSide > 0 else { throw RAWDevelopError.developFailed }

            let scale = min(1, Double(maxPixelSize) / Double(longSide))
            let developed = try session.develop(recipe.adjustments, options: RAWDevelop.Options(scaleFactor: scale, orientation: fileOrientation))

            let sourceScale = ImageAdjustmentRenderer.sourceScale(
                of: developed.image.extent, fullWidth: Int(native.width), fullHeight: Int(native.height)
            )
            image = ImageAdjustmentRenderer.apply(developed.remaining, to: developed.image, sourceScale: sourceScale)
        } catch RAWDevelopError.noDecoder {
            image = try previewRender(url: url, maxPixelSize: maxPixelSize, adjustments: recipe.adjustments, fileOrientation: fileOrientation)
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cgImage = developContext.createCGImage(
                  image, from: image.extent, format: .RGBA8, colorSpace: colorSpace, deferred: false
              )
        else { throw RAWDevelopError.developFailed }

        return cgImage
    }

    /// `adjustments` in full over the embedded preview, for a camera this Mac has no decoder for.
    private static func previewRender(
        url: URL, maxPixelSize: Int, adjustments: ImageAdjustmentDescription, fileOrientation: OrientationEdit?
    ) throws -> CIImage {
        guard let preview = make(url: url, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: false, fileOrientation: fileOrientation) else {
            throw RAWDevelopError.developFailed
        }

        let full = sourceSize(of: url)
        let image = CIImage(cgImage: preview)
        let sourceScale = ImageAdjustmentRenderer.sourceScale(
            of: image.extent, fullWidth: full.map { Int($0.width) }, fullHeight: full.map { Int($0.height) }
        )

        return ImageAdjustmentRenderer.apply(adjustments, to: image, sourceScale: sourceScale)
    }

    private static func developSession(url: URL, decoderVersion: String?) throws -> RAWDevelop.Session {
        do {
            return try RAWDevelop.Session(contentsOf: url, decoderVersion: decoderVersion)
        } catch let RAWDevelopError.unsupportedDecoderVersion(version) {
            Log.error(
                "\(url.lastPathComponent) was adjusted with RAW decoder version \(version), which this Mac does not offer; using the default"
            )
            return try RAWDevelop.Session(contentsOf: url)
        }
    }
}
