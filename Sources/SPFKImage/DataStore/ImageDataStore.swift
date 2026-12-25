// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import Foundation
import SPFKBase
import SPFKFileSystem
import UniformTypeIdentifiers

// MARK: - ImageDataStore

public actor ImageDataStore {
    /// Sharded cache root: `<inDirectory>/Data/Image/<shard>/<key><suffix>`
    public nonisolated let directoryURL: URL
    nonisolated let shardedDirectory: ShardedDirectory

    /// Session-scoped content fingerprint caches: fingerprint → the thumbnail file, or the key whose
    /// primary, holding it. Identical pixels inserted twice share one file through a hardlink.
    /// Rewriting an entry drops its cache entries first, so it never changes what another holds.
    private var thumbnailFingerprintCache: [Int: URL] = [:]
    private var primaryFingerprintCache: [Int: String] = [:]

    /// File naming constants - implementation detail of the disk layout.
    static let thumbSuffix = "_thumb.png"
    /// A variant thumbnail is `<key>_thumb-<variant>.png`.
    static let variantInfix = "_thumb-"
    static let fullSuffix = "_full"
    static let fullExtensions = ["png", "jpeg", "jpg"]

    public init(inDirectory: URL) throws {
        directoryURL = inDirectory.appendingPathComponent(CacheDirectoryName.data).appendingPathComponent("Image")
        shardedDirectory = ShardedDirectory(rootURL: directoryURL)
        try Self.ensureDirectory(at: directoryURL)
    }

    private static func ensureDirectory(at url: URL) throws {
        try FileSystem.ensureWritableDirectory(at: url)
    }

    // MARK: - Private Filename Helpers

    private nonisolated func thumbnailURL(for key: String) -> URL {
        shardedDirectory.fileURL(for: key, suffix: Self.thumbSuffix)
    }

    private nonisolated func thumbnailURL(for key: String, variant: CachedImageVariant) -> URL {
        shardedDirectory.fileURL(for: key, suffix: "\(Self.variantInfix)\(variant.name).png")
    }

    /// Every variant thumbnail written for `key`.
    private func variantThumbnailURLs(for key: String) -> [URL] {
        let prefix = key + Self.variantInfix

        guard let files = try? FileManager.default.contentsOfDirectory(
            at: shardedDirectory.shardURL(for: key),
            includingPropertiesForKeys: nil
        ) else { return [] }

        return files.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "png" }
    }

    private func primaryURL(for key: String, ext: String) -> URL {
        shardedDirectory.fileURL(for: key, suffix: "\(Self.fullSuffix).\(ext)")
    }

    /// Returns the existing primary image URL by probing each candidate extension.
    private func existingPrimaryURL(for key: String) -> URL? {
        let fm = FileManager.default
        for ext in Self.fullExtensions {
            let url = primaryURL(for: key, ext: ext)
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    private func deleteFiles(for key: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: thumbnailURL(for: key))
        for url in variantThumbnailURLs(for: key) {
            try? fm.removeItem(at: url)
        }
        for ext in Self.fullExtensions {
            try? fm.removeItem(at: primaryURL(for: key, ext: ext))
        }
    }

    /// Every key with a thumbnail, a primary, or both.
    private func entryKeys() -> [String] {
        let suffixes = [Self.thumbSuffix] + Self.fullExtensions.map { "\(Self.fullSuffix).\($0)" }
        let keys = suffixes.flatMap { shardedDirectory.entryKeys(suffix: $0) }

        let variantKeys = shardedDirectory.entryKeys(suffix: ".png").compactMap { name in
            name.range(of: Self.variantInfix).map { String(name[..<$0.lowerBound]) }
        }

        return Array(Set(keys + variantKeys))
    }
}

// MARK: - Public

extension ImageDataStore {
    public func insert(_ type: CachedImageType, cgImage: CGImage, for url: URL) throws {
        switch type {
        case .thumbnail:
            try insertThumbnail(cgImage: cgImage, url: url, at: thumbnailURL(for: url.cacheKey))
        case let .thumbnailVariant(variant):
            try insertThumbnail(cgImage: cgImage, url: url, at: thumbnailURL(for: url.cacheKey, variant: variant))
        case .fullQuality:
            try insertPrimary(cgImage: cgImage, url: url)
        }
    }

    /// Returns the cached CGImage for the given type, or nil if not cached.
    ///
    /// Thumbnail reads run off the actor, so many proceed at once. Every thumbnail write replaces
    /// the file atomically, so a read finds the whole file or none.
    @concurrent public nonisolated func fetch(_ type: CachedImageType, for url: URL) async -> CGImage? {
        let key = url.cacheKey

        switch type {
        case .thumbnail:
            // Decoded here, off the main actor. Left lazy, the PNG decode runs in the main
            // thread's Core Animation commit the first time a layer shows it.
            return Self.readImage(at: thumbnailURL(for: key), decodingImmediately: true)
        case let .thumbnailVariant(variant):
            return Self.readImage(at: thumbnailURL(for: key, variant: variant), decodingImmediately: true)
        case .fullQuality:
            return await fetchPrimary(key: key)
        }
    }

    private func fetchPrimary(key: String) -> CGImage? {
        existingPrimaryURL(for: key).flatMap { Self.readImage(at: $0) }
    }

    private nonisolated static func readImage(at fileURL: URL, decodingImmediately: Bool = false) -> CGImage? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? CGImage.create(from: data, decodingImmediately: decodingImmediately)
    }

    /// When the cached image for `url` was written, or nil when nothing is cached.
    ///
    /// Entries are keyed by URL with no content fingerprint, so a file rewritten at the same path
    /// keeps serving what was cached for its previous contents. A caller exposed to that -- an
    /// in-place render, or a library the user edits in other apps -- compares this against the
    /// file's own modification date and discards the entry when the file is newer.
    public func cacheDate(_ type: CachedImageType, for url: URL) -> Date? {
        let key = url.cacheKey

        let fileURL: URL?
        switch type {
        case .thumbnail:
            let thumbURL = thumbnailURL(for: key)
            fileURL = FileManager.default.fileExists(atPath: thumbURL.path) ? thumbURL : nil
        case let .thumbnailVariant(variant):
            let thumbURL = thumbnailURL(for: key, variant: variant)
            fileURL = FileManager.default.fileExists(atPath: thumbURL.path) ? thumbURL : nil
        case .fullQuality:
            fileURL = existingPrimaryURL(for: key)
        }

        guard let fileURL else { return nil }

        return try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Returns true if a thumbnail exists for the URL (does not load it).
    public func exists(url: URL) -> Bool {
        FileManager.default.fileExists(atPath: thumbnailURL(for: url.cacheKey).path)
    }

    public func delete(url: URL) {
        deleteFiles(for: url.cacheKey)
    }

    public func deleteAll() {
        let fm = FileManager.default
        guard let shardDirs = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return }

        for shardDir in shardDirs {
            guard (try? shardDir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            guard let files = try? fm.contentsOfDirectory(at: shardDir, includingPropertiesForKeys: nil) else { continue }
            for file in files {
                let name = file.lastPathComponent
                if name.hasSuffix(Self.thumbSuffix) ||
                    (name.contains(Self.variantInfix) && name.hasSuffix(".png")) ||
                    Self.fullExtensions.contains(where: { name.hasSuffix("\(Self.fullSuffix).\($0)") })
                {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }

    public func count() -> Int {
        entryKeys().count
    }

    /// Moves every cached image for `oldURL` to `newURL`, for a file that moved without its content
    /// changing. When `newURL` already has entries they win, and `oldURL`'s are deleted.
    ///
    /// Each moved entry is stamped with the current date, since a caller compares an entry's date
    /// against its file's and the moved file may be newer than the entry. **Only call this for a
    /// file verified to hold the same content** - the stamp is what asserts it. Copied rather than
    /// renamed, so the stamp cannot reach another key sharing the entry through a hardlink, and
    /// staged beside the destination so a concurrent thumbnail read never sees a partial copy.
    public func rekey(from oldURL: URL, to newURL: URL) throws {
        let oldKey = oldURL.cacheKey
        let newKey = newURL.cacheKey

        guard oldKey != newKey else { return }

        defer { deleteFiles(for: oldKey) }

        let fm = FileManager.default

        guard !fm.fileExists(atPath: thumbnailURL(for: newKey).path),
              existingPrimaryURL(for: newKey) == nil,
              variantThumbnailURLs(for: newKey).isEmpty
        else {
            return
        }

        var moves: [(from: URL, to: URL)] = []

        let thumbnail = thumbnailURL(for: oldKey)
        if fm.fileExists(atPath: thumbnail.path) {
            moves.append((thumbnail, thumbnailURL(for: newKey)))
        }

        for variant in variantThumbnailURLs(for: oldKey) {
            let name = newKey + variant.lastPathComponent.dropFirst(oldKey.count)
            moves.append((variant, shardedDirectory.shardURL(for: newKey).appendingPathComponent(name)))
        }

        if let primary = existingPrimaryURL(for: oldKey) {
            moves.append((primary, primaryURL(for: newKey, ext: primary.pathExtension)))
        }

        guard moves.isNotEmpty else { return }

        try shardedDirectory.ensureShardDirectory(for: newKey)

        let now = Date()

        for move in moves {
            let staging = move.to.appendingPathExtension("\(UUID().uuidString).staging")

            do {
                try fm.copyItem(at: move.from, to: staging)
                try fm.setAttributes([.modificationDate: now], ofItemAtPath: staging.path)
                try fm.moveItem(at: staging, to: move.to)
            } catch {
                try? fm.removeItem(at: staging)
                throw error
            }
        }

        thumbnailFingerprintCache = thumbnailFingerprintCache.filter { !$0.value.lastPathComponent.hasPrefix(oldKey) }
        primaryFingerprintCache = primaryFingerprintCache.filter { $0.value != oldKey }
    }

    @discardableResult
    public func prune(activeURLs: Set<URL>) -> Int {
        prune(activeKeys: Set(activeURLs.map(\.cacheKey)))
    }

    @discardableResult
    public func prune(activeKeys: Set<String>) -> Int {
        // An empty set means the caller could not enumerate what is live, not that nothing is.
        // Pruning against it deletes every entry here.
        guard activeKeys.isNotEmpty else { return 0 }

        var removedCount = 0

        for key in entryKeys() where !activeKeys.contains(key) {
            deleteFiles(for: key)
            removedCount += 1
        }

        return removedCount
    }

    /// No-op - each insert writes immediately.
    /// Kept for API symmetry with other stores.
    public func save() {}
}

// MARK: - Private Insert Helpers

extension ImageDataStore {
    private func insertThumbnail(cgImage: CGImage, url: URL, at destURL: URL) throws {
        let key = url.cacheKey

        let fingerprint = cgImage.fingerprint
        let existingURL = fingerprint.flatMap { thumbnailFingerprintCache[$0] }

        if existingURL == destURL, FileManager.default.fileExists(atPath: destURL.path) {
            return
        }

        thumbnailFingerprintCache = thumbnailFingerprintCache.filter { $0.value != destURL }

        if let existingURL {
            if existingURL != destURL, FileManager.default.fileExists(atPath: existingURL.path) {
                try shardedDirectory.ensureShardDirectory(for: key)
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.linkItem(at: existingURL, to: destURL)
                return
            }
        }

        guard let data = cgImage.pngRepresentation else {
            throw NSError(description: "Failed to create PNG thumbnail for \(url.lastPathComponent)")
        }

        try shardedDirectory.ensureShardDirectory(for: key)
        try data.write(to: destURL, options: .atomic)

        if let fingerprint {
            thumbnailFingerprintCache[fingerprint] = destURL
        }
    }

    private func insertPrimary(cgImage: CGImage, url: URL) throws {
        // JPEG unless the image has transparency: a 12 MP photo encodes in a fraction of the time
        // and size a PNG takes. Both are extensions every lookup probes.
        let hasAlpha = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(cgImage.alphaInfo)
        let storedType: UTType = hasAlpha ? .png : .jpeg
        let key = url.cacheKey
        let ext = storedType.preferredFilenameExtension ?? (storedType == .png ? "png" : "jpeg")
        let destURL = primaryURL(for: key, ext: ext)

        if let existing = existingPrimaryURL(for: key), existing != destURL {
            try? FileManager.default.removeItem(at: existing)
        }

        let fingerprint = cgImage.fingerprint
        let existingKey = fingerprint.flatMap { primaryFingerprintCache[$0] }

        if existingKey == key, FileManager.default.fileExists(atPath: destURL.path) {
            return
        }

        primaryFingerprintCache = primaryFingerprintCache.filter { $0.value != key }

        if let existingKey {
            let existingURL = primaryURL(for: existingKey, ext: ext)
            if existingURL != destURL, FileManager.default.fileExists(atPath: existingURL.path) {
                try shardedDirectory.ensureShardDirectory(for: key)
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.linkItem(at: existingURL, to: destURL)
                return
            }
        }

        try shardedDirectory.ensureShardDirectory(for: key)
        try cgImage.export(utType: storedType, to: destURL)

        if let fingerprint {
            primaryFingerprintCache[fingerprint] = key
        }
    }
}
