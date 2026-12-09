// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import ImageIO
import Testing

/// A JPEG as Photoshop saves one: an APP13 block holding an odd-sized IPTC resource, Photoshop's
/// resolution record at 72 ppi and an unknown resource, each padded to even length.
enum PhotoshopJPEGFixtures {
    struct Resource: Equatable {
        var id: UInt16
        var data: Data
    }

    static let resolutionInfoID: UInt16 = 0x03ED

    /// IPTC records 2:0, 2:25 and 2:120: 39 bytes.
    static let iptc: Data = {
        func record(_ dataset: UInt8, _ value: [UInt8]) -> [UInt8] {
            [0x1C, 2, dataset, UInt8(value.count >> 8), UInt8(value.count & 0xFF)] + value
        }
        return Data(record(0, [0, 4]) + record(25, Array("odd".utf8)) + record(120, Array("A Photoshop caption".utf8)))
    }()

    static let resources: [Resource] = [
        Resource(id: 0x0404, data: iptc),
        Resource(id: resolutionInfoID, data: Data([0x00, 0x48, 0, 0, 0, 1, 0, 1, 0x00, 0x48, 0, 0, 0, 1, 0, 1])),
        Resource(id: 0x0FA0, data: Data("abcde".utf8)),
    ]

    private static let photoshopPrefix = Data("Photoshop 3.0\0".utf8)

    static func block(_ resources: [Resource]) -> Data {
        resources.reduce(into: Data()) { bytes, resource in
            bytes += Data("8BIM".utf8) + [UInt8(resource.id >> 8), UInt8(resource.id & 0xFF), 0, 0]
            bytes += (0 ..< 4).reversed().map { UInt8(truncatingIfNeeded: resource.data.count >> (8 * $0)) }
            bytes += resource.data
            if resource.data.count % 2 == 1 { bytes.append(0) }
        }
    }

    /// A 64x48 JPEG from ImageIO with its own APP13 replaced by ``resources``, after the EXIF segment.
    static func jpeg() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        context.setFillColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 10, y: 10, width: 20, height: 12))
        let image = try #require(context.makeImage())

        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil))
        let tiff: [CFString: Any] = [
            kCGImagePropertyTIFFXResolution: 72, kCGImagePropertyTIFFYResolution: 72, kCGImagePropertyTIFFResolutionUnit: 2,
        ]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyTIFFDictionary: tiff] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))

        let base = output as Data
        var segments = try self.segments(base).filter { !isPhotoshop($0) }
        let exif = try #require(segments.firstIndex { $0.marker == 0xE1 && $0.payload.starts(with: Data("Exif\0\0".utf8)) })
        segments.insert((0xED, photoshopPrefix + block(resources)), at: exif + 1)

        var file = Data([0xFF, 0xD8])
        for segment in segments {
            let length = segment.payload.count + 2
            file += [0xFF, segment.marker, UInt8(length >> 8), UInt8(length & 0xFF)] + segment.payload
        }
        return try file + scan(base)
    }

    /// `data`'s marker segments from SOI up to SOS.
    static func segments(_ data: Data) throws -> [(marker: UInt8, payload: Data)] {
        let bytes = [UInt8](data)
        var segments: [(marker: UInt8, payload: Data)] = []
        var index = 2

        while index + 4 <= bytes.count, bytes[index] == 0xFF, bytes[index + 1] != 0xDA {
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            try #require(index + 2 + length <= bytes.count)
            segments.append((bytes[index + 1], Data(bytes[index + 4 ..< index + 2 + length])))
            index += 2 + length
        }

        return segments
    }

    /// From the SOS marker to the end.
    static func scan(_ data: Data) throws -> Data {
        let length = try segments(data).reduce(2) { $0 + 4 + $1.payload.count }
        return data.subdata(in: length ..< data.count)
    }

    private static func isPhotoshop(_ segment: (marker: UInt8, payload: Data)) -> Bool {
        segment.marker == 0xED && segment.payload.starts(with: photoshopPrefix)
    }

    /// Every APP13 resource, read as Adobe's apps read them: odd data must be followed by a pad
    /// byte. Nil when a block does not walk; empty when there is no block.
    static func strictResources(_ data: Data) throws -> [Resource]? {
        var resources: [Resource] = []

        for segment in try segments(data) where isPhotoshop(segment) {
            let bytes = [UInt8](segment.payload.dropFirst(photoshopPrefix.count))
            var index = 0

            while index < bytes.count {
                guard index + 12 <= bytes.count, bytes[index ..< index + 4].elementsEqual("8BIM".utf8) else { return nil }
                let id = UInt16(bytes[index + 4]) << 8 | UInt16(bytes[index + 5])
                var nameLength = 1 + Int(bytes[index + 6])
                if nameLength % 2 == 1 { nameLength += 1 }
                let sizeStart = index + 6 + nameLength
                guard sizeStart + 4 <= bytes.count else { return nil }
                let size = bytes[sizeStart ..< sizeStart + 4].reduce(0) { $0 << 8 | Int($1) }
                let dataStart = sizeStart + 4
                guard dataStart + size + size % 2 <= bytes.count else { return nil }
                resources.append(Resource(id: id, data: Data(bytes[dataStart ..< dataStart + size])))
                index = dataStart + size + size % 2
            }
        }

        return resources
    }

    /// Photoshop's horizontal resolution record, or nil when there is none.
    static func resolutionInfo(_ data: Data) throws -> Double? {
        guard let info = try strictResources(data)?.first(where: { $0.id == resolutionInfoID })?.data, info.count >= 16 else { return nil }
        let fixed = { (offset: Int) in info[info.startIndex + offset ..< info.startIndex + offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        guard fixed(0) == fixed(8) else { return nil }
        return Double(fixed(0)) / 65536
    }
}
