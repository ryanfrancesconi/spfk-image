// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import ImageIO
import SPFKBase
import SPFKFileSystem
import UniformTypeIdentifiers

/// Converts one image file into another format through ImageIO, or an ``ImageFileEncoder`` for a type ImageIO
/// cannot write.
///
/// Copies through ImageIO where that keeps the source's pixels and metadata, and renders upright through
/// Core Image where it would not; a RAW source with adjustments, a pinned decoder version or a develop that
/// differs from its decode is developed through ``RAWDevelop``. The output is written elsewhere and moved into place only once it reads back at
/// the size it was written at, so it never exists half-written.
public struct ImageFormatConverter: Sendable {
    public let source: ImageConversionSource

    public let formats: ImageConversionFormats

    public init(source: ImageConversionSource, formats: ImageConversionFormats = ImageConversionFormats()) {
        self.source = source
        self.formats = formats
    }

    /// Converts the source's primary image and returns the source as written, its output renamed by a
    /// `.unique` conflict. Neither `input` nor `originalInput` is ever written.
    @concurrent public func convert() async throws -> ImageConversionSource {
        try Task.checkCancellation()

        // Ahead of the conflict handling, which replaces an existing output.
        for protected in [source.input, source.originalInput].compactMap({ $0 })
            where FileSystem.isSameFile(source.output, protected)
        {
            throw ImageConversionError.outputReplacesInput(protected)
        }

        let identifier = source.options.keepsInputType ? try contentType(of: source.input) : source.options.format

        guard let type = UTType(identifier), formats.canWrite(type) else {
            throw ImageConversionError.unwritableType(identifier)
        }

        var converted = source

        converted.output = try await ImageFilePlacement.place(
            at: source.output,
            conflictScheme: source.options.conflictScheme,
            finderTagsSource: source.options.metadata.copiesFinderTags ? source.originalInput ?? source.input : nil
        ) { url in
            try write(to: url, type: type)
        }

        return converted
    }

    /// `url`'s type read from its bytes, so a HEIC named `.heif` reads as HEIC, which ImageIO writes.
    private func contentType(of url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)

        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(imageSource)
        else { throw ImageConversionError.unreadable(url) }

        return ImageFileWriting.fileType(for: type as String)
    }
}
