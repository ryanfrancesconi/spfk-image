// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKVisualBase
import UniformTypeIdentifiers

/// Develops a RAW file through `CIRAWFilter`, with Exposure, Temperature, Tint and Noise Reduction
/// applied inside the develop, where the sensor's headroom is still available.
///
/// The rest of an adjustment comes back in ``Developed/remaining``, for
/// ``ImageAdjustmentRenderer/apply(_:to:sourceScale:grainSeed:)`` to run on the developed image.
public struct RAWDevelop: Sendable {
    public struct Options: Sendable, Hashable {
        /// The output's size relative to the full image, limited to 0.001...1.
        public var scaleFactor: Double {
            didSet { scaleFactor = Self.limit(scaleFactor) }
        }

        public var isDraft: Bool

        /// The orientation to develop in, absolute against the stored pixels: nil is the file's own tag,
        /// `.up` the stored pixels as they are.
        public var orientation: OrientationEdit?

        public init(scaleFactor: Double = 1, isDraft: Bool = false, orientation: OrientationEdit? = nil) {
            self.scaleFactor = Self.limit(scaleFactor)
            self.isDraft = isDraft
            self.orientation = orientation
        }

        private static func limit(_ value: Double) -> Double {
            value.isFinite ? min(max(value, 0.001), 1) : 1
        }
    }

    /// A developed image, in the file's own orientation unless the options name another, and the
    /// adjustments the develop did not take.
    public struct Developed: Sendable {
        public let image: CIImage
        public let remaining: ImageAdjustmentDescription
    }

    /// Whether ImageIO reads `source` as a RAW image. The content decides, never the extension.
    public static func isRAW(_ source: CGImageSource) -> Bool {
        guard let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier)
        else { return false }

        return type.conforms(to: .rawImage)
    }

    public static func isRAW(contentsOf url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return isRAW(source)
    }

    /// Whether this Mac can develop the RAW file. Core Image opens some files it cannot develop, offering
    /// only the `None` decoder version, a zero native size, or no usable output; false for a file that is not RAW.
    public static func hasDecoder(contentsOf url: URL) -> Bool {
        guard isRAW(contentsOf: url), let filter = CIRAWFilter(imageURL: url) else { return false }
        return hasDecoder(filter)
    }

    /// ``Session/developsDifferentlyFromDecode`` without holding a session; false for a file that is
    /// not RAW or has no decoder. Opens the file's develop, which blocks its thread, unless the file
    /// records no `BaselineExposure`.
    public static func developsDifferentlyFromDecode(contentsOf url: URL) throws -> Bool {
        guard recordedBaselineExposure(contentsOf: url) != nil else { return false }

        do {
            return try Session(contentsOf: url).developsDifferentlyFromDecode
        } catch RAWDevelopError.noDecoder, RAWDevelopError.unreadable {
            return false
        }
    }

    /// Reads the output's extent, which is lazy and renders nothing.
    static func hasDecoder(_ filter: CIRAWFilter) -> Bool {
        hasDecoder(
            versions: filter.supportedDecoderVersions, nativeSize: filter.nativeSize, outputExtent: filter.outputImage?.extent
        )
    }

    static func hasDecoder(versions: [CIRAWDecoderVersion], nativeSize: CGSize, outputExtent: CGRect?) -> Bool {
        guard versions.contains(where: { $0 != CIRAWDecoderVersion.none }),
              nativeSize.width > 0, nativeSize.height > 0,
              let outputExtent
        else { return false }

        return !outputExtent.isEmpty && !outputExtent.isInfinite
    }

    /// The file developed with `adjustments`. A nil `decoderVersion` uses the system's current default.
    public static func develop(
        contentsOf url: URL,
        adjustments: ImageAdjustmentDescription = ImageAdjustmentDescription(),
        decoderVersion: String? = nil,
        options: Options = Options()
    ) throws -> Developed {
        try Session(contentsOf: url, decoderVersion: decoderVersion).develop(adjustments, options: options)
    }

    /// The decoder versions the system can develop the file with, and the one it uses by default; nil
    /// when the file is not RAW or this Mac has no decoder for it.
    public static func decoderVersions(contentsOf url: URL) -> (supported: [String], current: String)? {
        guard isRAW(contentsOf: url), let filter = CIRAWFilter(imageURL: url), hasDecoder(filter) else { return nil }
        return (filter.supportedDecoderVersions.map(\.rawValue), filter.decoderVersion.rawValue)
    }
}
