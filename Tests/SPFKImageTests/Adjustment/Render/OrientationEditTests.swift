// Copyright Ryan Francesconi. All Rights Reserved.

import CoreImage
import Foundation
import ImageIO
import SPFKBase
import SPFKVisualBase
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

/// The preview render's orientation checked against pixels: a 2×3 bitmap whose six values are distinct.
/// ``OrientationEdit/apply(to:)`` itself is tested in spfk-visual-base.
struct OrientationEditTests {
    typealias Grid = [[Int]]

    /// Two wide, three tall, top row first.
    static let values: Grid = [[20, 60], [100, 140], [180, 220]]

    private let context = CIContext()

    // MARK: - Pixel helpers

    static func image(_ grid: Grid) throws -> CGImage {
        let height = grid.count, width = grid[0].count
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let pixels = try #require(context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4))

        for row in 0 ..< height {
            for column in 0 ..< width {
                let offset = (row * width + column) * 4
                pixels[offset] = UInt8(grid[row][column])
                pixels[offset + 1] = 0
                pixels[offset + 2] = 0
            }
        }

        return try #require(context.makeImage())
    }

    /// The red channel, top row first, each value snapped to the nearest of ``values``.
    static func grid(_ image: CGImage) throws -> Grid {
        let width = image.width, height = image.height
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try #require(context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4))
        let known = values.flatMap { $0 }

        return (0 ..< height).map { row in
            (0 ..< width).map { column in
                let red = Int(pixels[(row * width + column) * 4])
                return known.min { abs($0 - red) < abs($1 - red) } ?? red
            }
        }
    }

    /// What ImageIO displays for a PNG of `grid` tagged `orientation`.
    static func displayed(_ grid: Grid, tag orientation: Int) throws -> Grid {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try image(grid), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))

        let source = try #require(CGImageSourceCreateWithData(data, nil))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3,
        ]

        return try Self.grid(try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)))
    }

    private func applied(_ edit: OrientationEdit, to grid: Grid) throws -> Grid {
        let output = edit.apply(to: CIImage(cgImage: try Self.image(grid)))
        #expect(output.extent.origin == .zero)
        return try Self.grid(try #require(context.createCGImage(output, from: output.extent)))
    }

    @Test(arguments: OrientationEdit.allCases)
    func thePreviewRenderIsOriented(edit: OrientationEdit) throws {
        let rendered = try #require(ImageAdjustmentRenderer().render(ImageAdjustmentDescription(), orientation: edit, source: Self.image(Self.values)))

        #expect(try Self.grid(rendered) == applied(edit, to: Self.values))
    }
}
