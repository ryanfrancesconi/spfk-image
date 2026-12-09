// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation

/// The size each converted file is reduced to, measured on the size it displays at. No limit enlarges a file.
public enum ImageSizeLimit: Codable, Hashable, Sendable {
    /// The longest side.
    case longEdge(pixels: Int)
    /// The shortest side, exactly.
    case shortEdge(pixels: Int)
    /// Within a `width × height` box taken as given, the tighter side exact. A `nil` side is unbounded.
    case fit(width: Int?, height: Int?)
    /// Both sides, between 0 and 100 exclusive.
    case percent(Double)

    /// The size a `width × height` image is reduced to, or `nil` when the limit would not make it smaller.
    public func limitedSize(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard width > 0, height > 0 else { return nil }

        let size: (width: Int, height: Int)

        switch self {
        case let .longEdge(pixels):
            guard let limited = ImageFormatConverter.limitedSize(.init(width: width, height: height), maxPixelSize: pixels) else {
                return nil
            }
            size = (limited.width, limited.height)

        case let .shortEdge(pixels):
            size = width <= height
                ? (pixels, Self.scaled(height, by: Double(pixels) / Double(width)))
                : (Self.scaled(width, by: Double(pixels) / Double(height)), pixels)

        case let .fit(boxWidth, boxHeight):
            let widthScale = boxWidth.map { Double($0) / Double(width) } ?? .infinity
            let heightScale = boxHeight.map { Double($0) / Double(height) } ?? .infinity

            if let boxWidth, widthScale <= heightScale {
                size = (boxWidth, Self.scaled(height, by: widthScale))
            } else if let boxHeight {
                size = (Self.scaled(width, by: heightScale), boxHeight)
            } else {
                return nil
            }

        case let .percent(percent):
            size = (Self.scaled(width, by: percent / 100), Self.scaled(height, by: percent / 100))
        }

        guard size.width <= width, size.height <= height, size.width < width || size.height < height else { return nil }
        return size
    }

    /// Whether ImageIO's own resize, given the target's long edge, writes the size this limit names.
    /// It can miss a short side by a pixel.
    var transcodesExactly: Bool {
        switch self {
        case .longEdge, .percent: true
        case .shortEdge, .fit: false
        }
    }

    /// `limit`, or `nil` when it names no size: a non-positive side, a box with no side, or a percent
    /// outside 0 to 100 exclusive.
    public static func sanitized(_ limit: ImageSizeLimit?) -> ImageSizeLimit? {
        switch limit {
        case .none:
            return nil

        case let .longEdge(pixels), let .shortEdge(pixels):
            return pixels > 0 ? limit : nil

        case let .fit(width, height):
            let width = width.flatMap { $0 > 0 ? $0 : nil }
            let height = height.flatMap { $0 > 0 ? $0 : nil }
            return width == nil && height == nil ? nil : .fit(width: width, height: height)

        case let .percent(percent):
            return percent.isFinite && percent > 0 && percent < 100 ? limit : nil
        }
    }

    private static func scaled(_ side: Int, by scale: Double) -> Int {
        max(1, Int((Double(side) * scale).rounded()))
    }
}
