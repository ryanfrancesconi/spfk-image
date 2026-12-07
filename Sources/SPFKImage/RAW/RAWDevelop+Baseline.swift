// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreImage
import Foundation
import ImageIO

extension RAWDevelop {
    /// Raised when the same settings develop differently, so an image cached from a develop is
    /// drawn again.
    public static let renderingVersion = 2

    /// Stops to add to the decoder's exposure so the file develops at the `BaselineExposure` it
    /// records. Core Image applies its own baseline for some cameras' DNGs, up to 0.75 EV off the
    /// recorded one; 0 for a file that records none.
    static func baselineCorrection(recorded: Double?, applied: Float) -> Float {
        guard let recorded, recorded.isFinite, applied.isFinite else { return 0 }
        return Float(recorded) - applied
    }

    /// The `BaselineExposure` a DNG records; nil for any other file.
    static func recordedBaselineExposure(contentsOf url: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any],
              let value = dng[kCGImagePropertyDNGBaselineExposure] as? NSNumber
        else { return nil }

        return value.doubleValue
    }
}
