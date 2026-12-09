// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation

/// The color space a converted image is written in. The raw values are stored in saved settings.
public enum ImageColorProfile: String, Codable, CaseIterable, Sendable {
    /// Each image stays in its own space.
    case keep
    case srgb
    case displayP3
    case adobeRGB

    /// The space written; nil for ``keep``.
    public var colorSpace: CGColorSpace? {
        switch self {
        case .keep: nil
        case .srgb: CGColorSpace(name: CGColorSpace.sRGB)
        case .displayP3: CGColorSpace(name: CGColorSpace.displayP3)
        case .adobeRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)
        }
    }
}
