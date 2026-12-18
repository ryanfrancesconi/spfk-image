// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKVisualBase

extension ImageAdjustmentRenderer {
    /// `kind` for the file at `url`, analyzed at ``autoAnalysisSize`` over `cropEdit`'s kept area with
    /// `orientation` applied. `nil` when it cannot be decoded. Security-scoped access is the caller's.
    ///
    /// - Parameter fileOrientation: the orientation the file displays with when it is not its own tag.
    @concurrent public static func autoAdjustments(
        contentsOf url: URL,
        orientation: OrientationEdit = .up,
        cropEdit: CropEdit = CropEdit(),
        kind: ImageAutoAdjustment = .adjust,
        fileOrientation: OrientationEdit? = nil
    ) async -> ImageAdjustmentDescription? {
        guard let image = await analysisImage(
            contentsOf: url, orientation: orientation, cropEdit: cropEdit, fileOrientation: fileOrientation
        ) else { return nil }

        return await kind.analyze(image)
    }

    /// The file at `url` decoded with its long edge at most `maxPixelSize`, `cropEdit`'s kept area
    /// with `orientation` applied: what an analysis of the picture as shown reads. `nil` when it
    /// cannot be decoded. Security-scoped access is the caller's.
    ///
    /// - Parameter fileOrientation: the orientation the file displays with when it is not its own tag.
    @concurrent public static func analysisImage(
        contentsOf url: URL,
        orientation: OrientationEdit = .up,
        cropEdit: CropEdit = CropEdit(),
        fileOrientation: OrientationEdit? = nil,
        maxPixelSize: Int = autoAnalysisSize
    ) async -> CIImage? {
        guard let decoded = await StillImageThumbnail.admitted(
            url: url, maxPixelSize: maxPixelSize, allowsEmbeddedThumbnail: false, fileOrientation: fileOrientation
        ) else { return nil }

        return orientation.apply(to: cropEdit.apply(to: CIImage(cgImage: decoded)))
    }

    /// The size the file at `url` displays at, its orientation tag applied, read from its header
    /// without decoding; a RAW whose image ImageIO cannot size decodes its embedded preview for it.
    /// `nil` when it cannot be read. Security-scoped access is the caller's.
    ///
    /// - Parameter fileOrientation: the orientation the file displays with when it is not its own tag.
    public static func displayedPixelSize(contentsOf url: URL, fileOrientation: OrientationEdit? = nil) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return nil }

        let width: Int
        let height: Int

        if let keyWidth = properties[kCGImagePropertyPixelWidth as String] as? Int,
           let keyHeight = properties[kCGImagePropertyPixelHeight as String] as? Int {
            width = keyWidth
            height = keyHeight
        } else if let preview = StillImageThumbnail.rawPreviewSize(of: source) {
            width = Int(preview.width)
            height = Int(preview.height)
        } else {
            return nil
        }

        let orientation = fileOrientation?.rawValue ?? properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        let size = ImageFormatConverter.displayedSize(width: width, height: height, orientation: orientation)
        return (size.width, size.height)
    }

    /// The long edge Auto analyzes at, whatever the file's size, so a file gets the same result
    /// alone or in a batch.
    public static let autoAnalysisSize = 1024

    /// Temperature and Tint making a small square around `point` gray, or nil when the point is
    /// outside `image`.
    ///
    /// `point` is in unit coordinates of `image` with the origin at the top left. `image` is the
    /// unadjusted source as shown, oriented: only Exposure renders before the temperature step, and it
    /// does not move hue.
    public static func whiteBalance(sampling point: CGPoint, in image: CIImage) -> (temperature: Double, tint: Double)? {
        WhiteBalanceAnalysis.balance(sampling: point, in: image)
    }
}
