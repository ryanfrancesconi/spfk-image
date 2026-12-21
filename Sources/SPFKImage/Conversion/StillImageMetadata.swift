// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import SPFKBase

/// When, where and on what a still was captured, written as EXIF by ``StillImageWriter``.
public struct StillImageMetadata: Sendable, Equatable {
    public let dateTimeOriginal: Date?

    /// Seconds east of UTC, or nil to write the date in UTC and state no offset.
    public let timeZoneOffset: Int?

    /// Decimal degrees. Both coordinates are nil unless both are valid.
    public let latitude: Double?
    public let longitude: Double?

    /// Meters, negative below sea level. Nil beyond a million, which its EXIF rational could not hold.
    public let altitude: Double?

    public let make: String?
    public let model: String?
    public let software: String?

    public init(
        dateTimeOriginal: Date? = nil,
        timeZoneOffset: Int? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        altitude: Double? = nil,
        make: String? = nil,
        model: String? = nil,
        software: String? = nil
    ) {
        self.dateTimeOriginal = dateTimeOriginal
        self.timeZoneOffset = timeZoneOffset.flatMap { TimeZone(secondsFromGMT: $0) == nil ? nil : $0 }

        if let latitude, let longitude, (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude) {
            self.latitude = latitude
            self.longitude = longitude
        } else {
            self.latitude = nil
            self.longitude = nil
        }

        self.altitude = altitude.flatMap { abs($0) <= 1_000_000 ? $0 : nil }
        self.make = make
        self.model = model
        self.software = software
    }
}

extension StillImageMetadata {
    /// The fields `scheme` keeps, or nil when it strips them all.
    func imageMetadata(scheme: ImageMetadataCopyScheme) -> CGMutableImageMetadata? {
        guard scheme != .stripAll else { return nil }

        let metadata = CGImageMetadataCreateMutable()

        func set(_ dictionary: CFString, _ values: [(key: CFString, value: CFTypeRef?)]) {
            for case let (key, value?) in values
                where !CGImageMetadataSetValueMatchingImageProperty(metadata, dictionary, key, value)
            {
                Log.error("Couldn't set \(key) in the still's metadata")
            }
        }

        let date = dateFields

        set(kCGImagePropertyExifDictionary, [
            (kCGImagePropertyExifDateTimeOriginal, date?.dateTime as CFString?),
            (kCGImagePropertyExifDateTimeDigitized, date?.dateTime as CFString?),
            (kCGImagePropertyExifSubsecTimeOriginal, date?.milliseconds as CFString?),
            (kCGImagePropertyExifOffsetTimeOriginal, date?.offset as CFString?),
            (kCGImagePropertyExifOffsetTimeDigitized, date?.offset as CFString?),
        ])

        set(kCGImagePropertyTIFFDictionary, [
            (kCGImagePropertyTIFFMake, make as CFString?),
            (kCGImagePropertyTIFFModel, model as CFString?),
            (kCGImagePropertyTIFFSoftware, software as CFString?),
        ])

        guard scheme != .copyAllExceptLocation else { return metadata }

        if let latitude, let longitude {
            set(kCGImagePropertyGPSDictionary, [
                (kCGImagePropertyGPSLatitude, abs(latitude) as CFNumber),
                (kCGImagePropertyGPSLatitudeRef, (latitude < 0 ? "S" : "N") as CFString),
                (kCGImagePropertyGPSLongitude, abs(longitude) as CFNumber),
                (kCGImagePropertyGPSLongitudeRef, (longitude < 0 ? "W" : "E") as CFString),
            ])
        }

        if let altitude {
            // ImageIO truncates an altitude given as a number to whole meters.
            let millimeters = Int((abs(altitude) * 1000).rounded())

            set(kCGImagePropertyGPSDictionary, [
                (kCGImagePropertyGPSAltitude, "\(millimeters)/1000" as CFString),
                (kCGImagePropertyGPSAltitudeRef, (altitude < 0 ? 1 : 0) as CFNumber),
            ])
        }

        return metadata
    }

    /// ``dateTimeOriginal`` in EXIF's spellings, rounded to the millisecond before it is split.
    private var dateFields: (dateTime: String, milliseconds: String, offset: String?)? {
        guard let dateTimeOriginal, let zone = TimeZone(secondsFromGMT: timeZoneOffset ?? 0) else { return nil }

        let total = (dateTimeOriginal.timeIntervalSince1970 * 1000).rounded()
        let seconds = (total / 1000).rounded(.down)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone

        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: seconds)
        )

        let dateTime = String(
            format: "%04d:%02d:%02d %02d:%02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )

        let offset = timeZoneOffset.map {
            String(format: "%@%02d:%02d", $0 < 0 ? "-" : "+", abs($0) / 3600, abs($0) % 3600 / 60)
        }

        return (dateTime, String(format: "%03d", Int(total - seconds * 1000)), offset)
    }
}
