// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import UniformTypeIdentifiers

#if os(macOS)
    import SPFKMetadataImage
#endif

extension ImageFormatConverter {
    /// Pads the Photoshop resources of a JPEG that ImageIO wrote, which drops the pad byte after an odd-sized
    /// resource it rewrites, so Adobe's apps read the block as damaged.
    static func repairPhotoshopResources(at url: URL, type: UTType) throws {
        #if os(macOS)
            guard type.identifier == UTType.jpeg.identifier,
                  let repaired = try JPEGFileEdit.repairingPhotoshopResources(in: Data(contentsOf: url))
            else { return }

            try repaired.write(to: url, options: .atomic)
        #endif
    }
}
