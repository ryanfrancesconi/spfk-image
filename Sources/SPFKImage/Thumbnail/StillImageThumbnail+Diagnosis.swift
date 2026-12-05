// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import SPFKBase

extension StillImageThumbnail {
    /// What the file system and ImageIO report of `url`, for a log line after a decode of it
    /// returned nil: its size, whether it is readable, and a fresh image source's status, image
    /// count, type and stored pixel size, and whether this Mac lacks a decoder for a RAW. The path is
    /// the caller's to print.
    public static func failureDescription(url: URL) -> String {
        var facts = [
            url.fileSize.map { "\($0) bytes" } ?? "size unknown",
            FileManager.default.isReadableFile(atPath: url.path) ? "readable" : "not readable",
        ]

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            facts.append("no image source")
            return facts.joined(separator: ", ")
        }

        facts.append("status \(statusName(CGImageSourceGetStatus(source)))")
        facts.append("\(CGImageSourceGetCount(source)) images")
        facts.append(CGImageSourceGetType(source).map { $0 as String } ?? "no type")

        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth],
           let height = properties[kCGImagePropertyPixelHeight] {
            facts.append("\(width) x \(height) px")
        } else {
            facts.append("no pixel size")
        }

        if RAWDevelop.isRAW(source), !RAWDevelop.hasDecoder(contentsOf: url) {
            facts.append("no RAW decoder for this camera")
        }

        return facts.joined(separator: ", ")
    }

    private static func statusName(_ status: CGImageSourceStatus) -> String {
        switch status {
        case .statusComplete: "complete"
        case .statusIncomplete: "incomplete"
        case .statusReadingHeader: "reading header"
        case .statusUnknownType: "unknown type"
        case .statusInvalidData: "invalid data"
        case .statusUnexpectedEOF: "unexpected end of file"
        @unknown default: "\(status.rawValue)"
        }
    }
}
