// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO

extension ImageFormatConverter {
    /// Destination properties stating `resolution` in pixels per inch; empty for nil.
    static func resolutionProperties(_ resolution: Double?) -> [CFString: Any] {
        guard let resolution else { return [:] }
        return [kCGImagePropertyDPIWidth: resolution, kCGImagePropertyDPIHeight: resolution]
    }

    /// Sets IFD0's resolution to `resolution` pixels per inch. A JPEG takes its resolution from these over the
    /// destination properties.
    static func setResolution(_ metadata: CGMutableImageMetadata, _ resolution: Double?) {
        guard let resolution else { return }

        let values: [(CFString, CFNumber)] = [
            (kCGImagePropertyTIFFXResolution, resolution as CFNumber),
            (kCGImagePropertyTIFFYResolution, resolution as CFNumber),
            (kCGImagePropertyTIFFResolutionUnit, 2 as CFNumber),
        ]

        for (key, value) in values {
            CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary, key, value)
        }
    }
}
