// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import Foundation
import SPFKBase
import SPFKFileSystem

/// Puts one written image in place, for ``ImageFormatConverter``, ``StillImageWriter`` and a caller with its own encoder.
public enum ImageFilePlacement {
    /// Runs `write` in a ``BlockingCallLimiter`` slot against a temporary file, then moves that file to `output`,
    /// so an output is never half-written and a failed or cancelled write leaves an existing one alone.
    ///
    /// Only the disk is checked, so concurrent writers must have settled their names apart.
    ///
    /// - Parameter finderTagsSource: the file whose Finder tags the output takes, nil for none.
    /// - Returns: the URL written, renamed by a `.unique` conflict.
    public static func place(
        at output: URL,
        conflictScheme: FileConflictScheme,
        finderTagsSource: URL?,
        write: @Sendable (URL) throws -> Void
    ) async throws -> URL {
        var output = output

        if output.exists {
            switch conflictScheme {
            case .overwrite:
                break

            case .error:
                throw ImageConversionError.outputExists(output)

            case .unique:
                output = FileSystem.nextAvailableURL(output)
            }
        }

        let workDirectory = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: output,
            create: true
        )

        defer { try? FileManager.default.removeItem(at: workDirectory) }

        let written = workDirectory.appending(component: output.lastPathComponent, directoryHint: .notDirectory)

        try await BlockingCallLimiter.shared.run {
            try Task.checkCancellation()

            try autoreleasepool {
                try write(written)
            }
        }

        #if os(macOS)
            try finderTagsSource?.copyFinderTags(to: written)
        #endif

        try Task.checkCancellation()

        if output.exists {
            // New metadata only, or the replaced file's own Finder tags survive into its replacement.
            _ = try FileManager.default.replaceItemAt(output, withItemAt: written, options: .usingNewMetadataOnly)
        } else {
            try FileManager.default.moveItem(at: written, to: output)
        }

        return output
    }
}
