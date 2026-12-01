// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation

/// A picture drawn once into premultiplied RGBA, 8 bits a channel, in its own color space when that
/// is RGB and sRGB otherwise. The caller owns `bytes`.
struct PremultipliedPixels {
    let bytes: UnsafeMutableRawPointer
    let width: Int
    let height: Int
    let colorSpace: CGColorSpace

    var count: Int { width * height }
    var bytesPerRow: Int { width * 4 }

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let colorSpace = image.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil })
              ?? CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }

        let bytes = UnsafeMutableRawPointer.allocate(byteCount: width * height * 4, alignment: 16)
        guard let context = CGContext(
            data: bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            bytes.deallocate()
            return nil
        }

        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        self.bytes = bytes
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
    }

    func deallocate() { bytes.deallocate() }
}
