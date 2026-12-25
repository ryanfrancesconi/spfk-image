// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import SPFKBase
import SPFKBaseTesting
import SPFKTesting
import Testing
import UniformTypeIdentifiers

@testable import SPFKImage

@MainActor
@Suite(.tags(.file))
final class ImageDataStoreTests: BinTestCase {
    // MARK: - Helpers

    /// Creates a synthetic CGImage round-tripped through the given format
    /// so that `cgImage.utType` is set (required by `insertPrimary`).
    private func syntheticImage(
        width: Int = 200,
        height: Int = 200,
        utType: UTType = .jpeg
    ) throws -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let raw = context.makeImage()!
        let data = try raw.dataRepresentation(utType: utType)
        return try CGImage.create(from: data)
    }

    private func fakeURL(index: Int) -> URL {
        URL(string: "file:///fake/audio/track_\(index).mp3")!
    }

    /// Inserts both primary and thumbnail for a given image (mirrors cacheImages behavior).
    private func insertBoth(
        _ store: ImageDataStore,
        cgImage: CGImage,
        thumbnail: CGImage? = nil,
        url: URL
    ) async throws {
        try await store.insert(.fullQuality, cgImage: cgImage, for: url)
        let thumb = thumbnail ?? cgImage.scaled(to: CGSize(width: 32, height: 32))!
        try await store.insert(.thumbnail, cgImage: thumb, for: url)
    }

    // MARK: - Tests

    @Test func insertAndFetchThumbnail() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 0)

        try await insertBoth(store, cgImage: try syntheticImage(), url: url)

        let thumb = await store.fetch(.thumbnail, for: url)
        #expect(thumb != nil)
        #expect(thumb?.width == 32)
        #expect(thumb?.height == 32)
    }

    @Test func insertAndFetchFullJPEG() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 1)

        try await insertBoth(store, cgImage: try syntheticImage(), url: url)

        let full = await store.fetch(.fullQuality, for: url)
        #expect(full != nil)
        #expect(full?.width == 200)
        #expect(full?.height == 200)
    }

    @Test func insertAndFetchFullPNG() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 2)

        try await insertBoth(store, cgImage: try syntheticImage(utType: .png), url: url)

        let full = await store.fetch(.fullQuality, for: url)
        #expect(full != nil)
        #expect(full?.width == 200)
        #expect(full?.height == 200)
    }

    @Test func overwriteFormatChange() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 3)

        // Insert as JPEG
        let jpegImage = try syntheticImage(utType: .jpeg)
        try await insertBoth(store, cgImage: jpegImage, url: url)
        #expect(await store.fetch(.fullQuality, for: url) != nil)

        // Re-insert as PNG - old .jpg should be deleted
        let pngImage = try syntheticImage(utType: .png)
        try await insertBoth(store, cgImage: pngImage, url: url)

        let key = url.cacheKey
        let shard = String(key.prefix(2))
        let jpgURL = bin.appendingPathComponent("Data/Image/\(shard)/\(key)_full.jpeg")
        #expect(!FileManager.default.fileExists(atPath: jpgURL.path))

        let full = await store.fetch(.fullQuality, for: url)
        #expect(full != nil)
    }

    @Test func existsReturnsTrueAfterInsert() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 4)
        #expect(await store.exists(url: url) == false)

        try await insertBoth(store, cgImage: try syntheticImage(), url: url)
        #expect(await store.exists(url: url) == true)
    }

    @Test func deleteRemovesFiles() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 5)

        try await insertBoth(store, cgImage: try syntheticImage(), url: url)
        #expect(await store.exists(url: url))

        await store.delete(url: url)
        #expect(await store.exists(url: url) == false)
        #expect(await store.fetch(.fullQuality, for: url) == nil)
    }

    @Test func deleteAll() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)

        for i in 0 ..< 5 {
            try await insertBoth(store, cgImage: try syntheticImage(), url: fakeURL(index: i))
        }
        #expect(await store.count() == 5)

        await store.deleteAll()
        #expect(await store.count() == 0)
    }

    @Test func prune() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        var urls: [URL] = []

        for i in 0 ..< 10 {
            let url = fakeURL(index: i)
            try await insertBoth(store, cgImage: try syntheticImage(), url: url)
            urls.append(url)
        }

        let activeURLs = Set(urls.prefix(3))
        let removed = await store.prune(activeURLs: activeURLs)
        #expect(removed == 7)
        #expect(await store.count() == 3)
    }

    @Test func emptyStoreCountIsZero() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)

        #expect(await store.count() == 0)
    }

    @Test func fetchMissingReturnsNil() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 99)

        #expect(await store.fetch(.thumbnail, for: url) == nil)
        #expect(await store.fetch(.fullQuality, for: url) == nil)
    }

    @Test func insertWithExplicitThumbnail() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 10)
        let fullImage = try syntheticImage(width: 400, height: 400, utType: .png)
        let thumbImage = try syntheticImage(width: 32, height: 32)

        try await insertBoth(store, cgImage: fullImage, thumbnail: thumbImage, url: url)

        let thumb = await store.fetch(.thumbnail, for: url)
        #expect(thumb != nil)
        #expect(thumb?.width == 32)

        let full = await store.fetch(.fullQuality, for: url)
        #expect(full != nil)
        #expect(full?.width == 400)
    }

    @Test func insertSingleThumbnail() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 11)
        let thumbImage = try syntheticImage(width: 32, height: 32)

        try await store.insert(.thumbnail, cgImage: thumbImage, for: url)

        let thumb = await store.fetch(.thumbnail, for: url)
        #expect(thumb != nil)
        #expect(thumb?.width == 32)

        // No primary was inserted
        #expect(await store.fetch(.fullQuality, for: url) == nil)
    }

    @Test func insertSinglePrimary() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 12)
        let fullImage = try syntheticImage(width: 300, height: 300)

        try await store.insert(.fullQuality, cgImage: fullImage, for: url)

        let full = await store.fetch(.fullQuality, for: url)
        #expect(full != nil)
        #expect(full?.width == 300)

        // No thumbnail was inserted
        #expect(await store.fetch(.thumbnail, for: url) == nil)
    }

    // MARK: - Fingerprint deduplication

    /// Inserting the same CGImage for two different audio URLs should produce two thumbnail
    /// files that share an inode (hardlink), not two independent copies.
    @Test func thumbnailDeduplicatesViaHardlink() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let image = try syntheticImage(width: 100, height: 100)
        let url1 = fakeURL(index: 200)
        let url2 = fakeURL(index: 201)

        try await store.insert(.thumbnail, cgImage: image, for: url1)
        try await store.insert(.thumbnail, cgImage: image, for: url2)

        let key1 = url1.cacheKey
        let key2 = url2.cacheKey
        let shard1 = String(key1.prefix(2))
        let shard2 = String(key2.prefix(2))
        let file1 = bin.appendingPathComponent("Data/Image/\(shard1)/\(key1)_thumb.png")
        let file2 = bin.appendingPathComponent("Data/Image/\(shard2)/\(key2)_thumb.png")

        let attrs1 = try FileManager.default.attributesOfItem(atPath: file1.path)
        let attrs2 = try FileManager.default.attributesOfItem(atPath: file2.path)

        let inode1 = attrs1[.systemFileNumber] as? UInt64
        let inode2 = attrs2[.systemFileNumber] as? UInt64

        #expect(inode1 != nil)
        #expect(inode1 == inode2)
    }

    /// Inserting the same CGImage as a primary for two different audio URLs should produce
    /// two primary files that share an inode.
    @Test func primaryDeduplicatesViaHardlink() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let image = try syntheticImage(width: 100, height: 100, utType: .jpeg)
        let url1 = fakeURL(index: 202)
        let url2 = fakeURL(index: 203)

        try await store.insert(.fullQuality, cgImage: image, for: url1)
        try await store.insert(.fullQuality, cgImage: image, for: url2)

        let key1 = url1.cacheKey
        let key2 = url2.cacheKey
        let shard1 = String(key1.prefix(2))
        let shard2 = String(key2.prefix(2))
        let file1 = bin.appendingPathComponent("Data/Image/\(shard1)/\(key1)_full.jpeg")
        let file2 = bin.appendingPathComponent("Data/Image/\(shard2)/\(key2)_full.jpeg")

        let attrs1 = try FileManager.default.attributesOfItem(atPath: file1.path)
        let attrs2 = try FileManager.default.attributesOfItem(atPath: file2.path)

        let inode1 = attrs1[.systemFileNumber] as? UInt64
        let inode2 = attrs2[.systemFileNumber] as? UInt64

        #expect(inode1 != nil)
        #expect(inode1 == inode2)
    }

    /// Distinct images inserted for different URLs must not share an inode.
    @Test func distinctImagesHaveDifferentInodes() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let imageA = try syntheticImage(width: 100, height: 100)
        let imageB = try syntheticImage(width: 200, height: 200)
        let url1 = fakeURL(index: 204)
        let url2 = fakeURL(index: 205)

        try await store.insert(.thumbnail, cgImage: imageA, for: url1)
        try await store.insert(.thumbnail, cgImage: imageB, for: url2)

        let key1 = url1.cacheKey
        let key2 = url2.cacheKey
        let shard1 = String(key1.prefix(2))
        let shard2 = String(key2.prefix(2))
        let file1 = bin.appendingPathComponent("Data/Image/\(shard1)/\(key1)_thumb.png")
        let file2 = bin.appendingPathComponent("Data/Image/\(shard2)/\(key2)_thumb.png")

        let attrs1 = try FileManager.default.attributesOfItem(atPath: file1.path)
        let attrs2 = try FileManager.default.attributesOfItem(atPath: file2.path)

        let inode1 = attrs1[.systemFileNumber] as? UInt64
        let inode2 = attrs2[.systemFileNumber] as? UInt64

        #expect(inode1 != nil)
        #expect(inode2 != nil)
        #expect(inode1 != inode2)
    }

    /// Two same-size images whose leading rows match must not be deduplicated. Album covers
    /// with a white band above the artwork are the real case: hardlinking them serves one
    /// album's cover for another's, and a `fetch` cannot tell that it happened.
    @Test func imagesSharingLeadingRowsAreNotDeduplicated() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let imageA = try bandedImage(bodyRed: 1)
        let imageB = try bandedImage(bodyRed: 0)
        let url1 = fakeURL(index: 206)
        let url2 = fakeURL(index: 207)

        try await store.insert(.thumbnail, cgImage: imageA, for: url1)
        try await store.insert(.thumbnail, cgImage: imageB, for: url2)

        let fetchedA = try #require(await store.fetch(.thumbnail, for: url1))
        let fetchedB = try #require(await store.fetch(.thumbnail, for: url2))

        #expect(fetchedA.hasEqualPixelData(imageA))
        #expect(fetchedB.hasEqualPixelData(imageB))
    }

    /// Rewriting a key with different pixels must not leave its previous image linkable: a later
    /// insert of that previous image for another key has to get that image, not the rewrite.
    @Test(arguments: [CachedImageType.thumbnail, .fullQuality])
    func rewritingAKeyDoesNotLeaveItsOldImageLinkable(type: CachedImageType) async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let imageX = try bandedImage(bodyRed: 1)
        let imageY = try bandedImage(bodyRed: 0)
        let urlA = fakeURL(index: 300)
        let urlC = fakeURL(index: 301)

        try await store.insert(type, cgImage: imageX, for: urlA)
        try await store.insert(type, cgImage: imageY, for: urlA)
        try await store.insert(type, cgImage: imageX, for: urlC)

        let fetchedA = try #require(await store.fetch(type, for: urlA))
        let fetchedC = try #require(await store.fetch(type, for: urlC))

        #expect(fetchedA.hasEqualPixelData(imageY))
        #expect(fetchedC.hasEqualPixelData(imageX))
    }

    /// A second insert of the same pixels for the same key must leave the entry in place.
    @Test(arguments: [CachedImageType.thumbnail, .fullQuality])
    func reinsertingTheSameImageForTheSameURLKeepsTheEntry(type: CachedImageType) async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let image = try syntheticImage(utType: .png)
        let url = fakeURL(index: 302)

        try await store.insert(type, cgImage: image, for: url)
        try await store.insert(type, cgImage: image, for: url)

        #expect(await store.fetch(type, for: url) != nil)
    }

    @Test func pruneRemovesAnEntryWithOnlyAPrimary() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let urlA = fakeURL(index: 303)
        let urlB = fakeURL(index: 304)

        try await store.insert(.fullQuality, cgImage: try syntheticImage(), for: urlA)

        let removed = await store.prune(activeURLs: [urlB])

        #expect(removed == 1)
        #expect(await store.fetch(.fullQuality, for: urlA) == nil)
    }

    /// A solid image drawn in memory, so it carries no source type.
    private func drawnImage(alphaInfo: CGImageAlphaInfo, alpha: CGFloat = 1) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alphaInfo.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.4, alpha: alpha)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        return try #require(context.makeImage())
    }

    private func storedPrimaryExtensions(for url: URL) -> [String] {
        let key = url.cacheKey
        let shard = bin.appendingPathComponent("Data/Image/\(key.prefix(2))")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: shard.path)) ?? []
        return names.filter { $0.hasPrefix("\(key)_full.") }.map { ($0 as NSString).pathExtension }
    }

    @Test func anOpaqueImageIsStoredAsJPEG() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 310)
        let opaque = try drawnImage(alphaInfo: .noneSkipLast)
        let png = try CGImage.create(from: opaque.dataRepresentation(utType: .png))

        try await store.insert(.fullQuality, cgImage: png, for: url)

        #expect(storedPrimaryExtensions(for: url) == ["jpeg"])
        #expect(await store.fetch(.fullQuality, for: url) != nil)
    }

    @Test func anImageWithTransparencyIsStoredAsPNG() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 311)

        try await store.insert(.fullQuality, cgImage: drawnImage(alphaInfo: .premultipliedLast, alpha: 0.5), for: url)

        #expect(storedPrimaryExtensions(for: url) == ["png"])
    }

    @Test func anImageWithNoSourceTypeIsStored() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 312)
        let drawn = try drawnImage(alphaInfo: .noneSkipLast)
        #expect(drawn.utType == nil)

        try await store.insert(.fullQuality, cgImage: drawn, for: url)

        #expect(await store.fetch(.fullQuality, for: url) != nil)
    }

    @Test func aTIFFSourceIsStoredWhereFetchFindsIt() async throws {
        deleteBinOnExit = true
        let store = try ImageDataStore(inDirectory: bin)
        let url = fakeURL(index: 305)
        let png = try syntheticImage(utType: .png)
        let tiff = try CGImage.create(from: png.dataRepresentation(utType: .tiff))
        #expect(tiff.utType as String? == UTType.tiff.identifier)

        try await store.insert(.fullQuality, cgImage: tiff, for: url)

        let fetched = try #require(await store.fetch(.fullQuality, for: url))
        #expect(fetched.hasEqualPixelData(tiff))
    }

    /// A 200x200 PNG with a white top band and a solid body of the given red component.
    /// Round-tripped losslessly so the decoded leading rows stay byte-identical between the two.
    private func bandedImage(bodyRed: CGFloat) throws -> CGImage {
        let side = 200
        let context = try #require(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(red: bodyRed, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side - 20))

        let raw = try #require(context.makeImage())
        return try CGImage.create(from: raw.dataRepresentation(utType: .png))
    }
}
