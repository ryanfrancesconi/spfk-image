// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import SPFKBase
import SPFKVisualBase

/// One file's conversion: where ``ImageFormatConverter`` reads, where it writes, and how.
public struct ImageConversionSource: Sendable {
    public var input: URL
    public var output: URL
    public var options: ImageConversionOptions

    /// The file ``input`` stands in for, when it is a render of that file with pending edits applied.
    /// The output may not replace this file any more than it may replace ``input``.
    public var originalInput: URL?

    /// Pending adjustments rendered into the output. The input is only read.
    public var adjustments: ImageAdjustmentDescription?

    /// A pending rotation or mirror rendered into the output, after ``adjustments``.
    public var orientation: OrientationEdit

    /// A pending crop rendered into the output, in the displayed picture before ``adjustments``.
    public var crop: CropEdit

    /// The decoder version a RAW input is developed with, nil for the system's default. Ignored for any
    /// other input.
    public var rawDecoderVersion: String?

    /// An XMP packet laid over the metadata copied from ``input``, such as a camera RAW's sidecar: each
    /// top-level property it holds replaces the input's, and an empty one clears it. The metadata scheme
    /// applies afterwards, so it strips the overlay as it strips the input's own.
    public var overlayXMP: String?

    /// The orientation the file displays with when it is not its own tag, such as a camera RAW's
    /// sidecar orientation. Setting one renders the output, since a copy would keep the input's tag.
    public var fileOrientation: OrientationEdit?

    public init(
        input: URL,
        output: URL,
        options: ImageConversionOptions,
        originalInput: URL? = nil,
        adjustments: ImageAdjustmentDescription? = nil,
        orientation: OrientationEdit = .up,
        crop: CropEdit = CropEdit(),
        rawDecoderVersion: String? = nil,
        overlayXMP: String? = nil,
        fileOrientation: OrientationEdit? = nil
    ) {
        self.input = input
        self.output = output
        self.options = options
        self.originalInput = originalInput
        self.adjustments = adjustments
        self.orientation = orientation
        self.crop = crop
        self.rawDecoderVersion = rawDecoderVersion
        self.overlayXMP = overlayXMP
        self.fileOrientation = fileOrientation
    }

    var hasAdjustments: Bool {
        adjustments.map { !$0.effective.isEmpty } ?? false
    }

    /// Whether the output needs a decode: neither a transcode nor a rewrap can take a pending edit or a
    /// ``fileOrientation``, nor develop with a pinned RAW decoder version.
    var rendersEdits: Bool {
        hasAdjustments || !orientation.isIdentity || !crop.isIdentity || rawDecoderVersion != nil || fileOrientation != nil
    }

    /// Whether an edit needs a RAW input developed through ``RAWDevelop`` rather than decoded by ImageIO.
    var developsRAW: Bool {
        hasAdjustments || rawDecoderVersion != nil
    }

    /// The input's orientation: ``fileOrientation``, else the tag in `properties`.
    func inputOrientation(_ properties: [String: Any]) -> OrientationEdit {
        fileOrientation ?? OrientationEdit(rawValue: properties[kCGImagePropertyOrientation as String] as? Int ?? 1) ?? .up
    }

    /// The orientation the output displays with, from the source's own tag and ``orientation``.
    func displayedOrientation(fileOrientation: Int) -> Int {
        orientation.applied(toFileOrientation: fileOrientation)
    }

    /// The size the output displays at before any resize: the upright picture, cropped, then turned.
    func displayedSize(width: Int, height: Int, fileOrientation: Int) -> ImageFormatConverter.PixelSize {
        let upright = ImageFormatConverter.displayedSize(width: width, height: height, orientation: fileOrientation)
        let kept = crop.keptPixelSize(imageWidth: upright.width, imageHeight: upright.height)

        return orientation.swapsDimensions
            ? ImageFormatConverter.PixelSize(width: kept.height, height: kept.width)
            : ImageFormatConverter.PixelSize(width: kept.width, height: kept.height)
    }
}
