// Copyright Ryan Francesconi. All Rights Reserved.

import CoreGraphics
import Foundation
import Testing

@testable import SPFKImage

struct TransparencyFlattenTests {
    private enum Fixture: Error { case unbuilt }

    /// A `size` x `size` premultiplied RGBA picture, clear, with `draw` applied.
    private func picture(
        size: Int = 16, space: CFString = CGColorSpace.sRGB, draw: (CGContext) -> Void = { _ in }
    ) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: space),
              let context = CGContext(
                  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              )
        else { throw Fixture.unbuilt }
        draw(context)
        guard let image = context.makeImage() else { throw Fixture.unbuilt }
        return image
    }

    /// A picture over `bytes`, RGBA rows top first, stored as `alphaInfo`.
    private func picture(bytes: [UInt8], width: Int, alphaInfo: CGImageAlphaInfo) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                  width: width, height: bytes.count / 4 / width, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: alphaInfo.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw Fixture.unbuilt }
        return image
    }

    /// The red, green and blue of the pixel at `x`, `y` (rows top first) of a flattened picture.
    private func rgb(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { throw Fixture.unbuilt }
        let offset = y * image.bytesPerRow + x * 4
        return [bytes[offset], bytes[offset + 1], bytes[offset + 2]]
    }

    private func flattened(_ image: CGImage) throws -> (image: CGImage, onWhite: Bool) {
        guard case let .flattened(result, onWhite) = TransparencyFlatten.flattened(image) else { throw Fixture.unbuilt }
        return (result, onWhite)
    }

    // MARK: - Background choice

    @Test func darkInkOnClearGoesOnWhite() throws {
        let image = try picture { context in
            context.setFillColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)
            context.fill(CGRect(x: 4, y: 4, width: 8, height: 8))
        }

        let (result, onWhite) = try flattened(image)

        #expect(onWhite)
        #expect(try rgb(result, x: 0, y: 0) == [255, 255, 255])
        #expect(try rgb(result, x: 8, y: 8) == rgb(image, x: 8, y: 8))
        #expect(result.alphaInfo == .noneSkipLast)
    }

    @Test func lightInkOnClearGoesOnBlack() throws {
        let image = try picture { context in
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 4, y: 4, width: 8, height: 8))
        }

        let (result, onWhite) = try flattened(image)

        #expect(!onWhite)
        #expect(try rgb(result, x: 0, y: 0) == [0, 0, 0])
        #expect(try rgb(result, x: 8, y: 8) == [255, 255, 255])
    }

    /// Each channel becomes `premultiplied + (1 - alpha) * 255` on white.
    @Test func aHalfTransparentPixelIsComposited() throws {
        let black: [UInt8] = [0, 0, 0, 255], clear: [UInt8] = [0, 0, 0, 0], halfGray: [UInt8] = [64, 64, 64, 128]
        let bytes = black + black + halfGray + clear
        let image = try picture(bytes: bytes, width: 4, alphaInfo: .premultipliedLast)

        let (result, onWhite) = try flattened(image)

        let expected: UInt8 = 64 + (255 - 128)
        #expect(onWhite)
        #expect(try rgb(result, x: 2, y: 0) == [expected, expected, expected])
        #expect(try rgb(result, x: 0, y: 0) == [0, 0, 0])
        #expect(try rgb(result, x: 3, y: 0) == [255, 255, 255])
    }

    // MARK: - Pictures left alone

    @Test func anOpaquePictureWithAnAlphaChannelComesBackAsGiven() throws {
        let image = try picture { context in
            context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }

        guard case let .asGiven(result) = TransparencyFlatten.flattened(image) else {
            Issue.record("expected the picture as given")
            return
        }
        #expect(result === image)
    }

    @Test func aPictureWithNoAlphaChannelComesBackAsGiven() throws {
        let bytes: [UInt8] = [10, 20, 30, 0, 40, 50, 60, 0]
        let image = try picture(bytes: bytes, width: 2, alphaInfo: .noneSkipLast)

        guard case let .asGiven(result) = TransparencyFlatten.flattened(image) else {
            Issue.record("expected the picture as given")
            return
        }
        #expect(result === image)
    }

    @Test func aFullyClearPictureIsEmpty() throws {
        let image = try picture()

        guard case .empty = TransparencyFlatten.flattened(image) else {
            Issue.record("expected an empty picture")
            return
        }
    }

    // MARK: - Storage

    @Test func aNonPremultipliedPictureFlattensLikeItsPremultipliedForm() throws {
        let straight: [UInt8] = [0, 0, 0, 255, 255, 0, 0, 51, 0, 0, 0, 0, 0, 255, 0, 255]
        let premultiplied: [UInt8] = [0, 0, 0, 255, 51, 0, 0, 51, 0, 0, 0, 0, 0, 255, 0, 255]

        let fromStraight = try flattened(picture(bytes: straight, width: 2, alphaInfo: .last))
        let fromPremultiplied = try flattened(picture(bytes: premultiplied, width: 2, alphaInfo: .premultipliedLast))

        #expect(fromStraight.onWhite == fromPremultiplied.onWhite)
        for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            #expect(try rgb(fromStraight.image, x: x, y: y) == rgb(fromPremultiplied.image, x: x, y: y))
        }
    }

    @Test func aDisplayP3PictureStaysInDisplayP3() throws {
        let image = try picture(space: CGColorSpace.displayP3) { context in
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 4, y: 4, width: 8, height: 8))
        }

        let (result, _) = try flattened(image)

        #expect(result.colorSpace?.name == CGColorSpace.displayP3)
    }

    // MARK: - Summary

    @Test func aPictureHalfCoveredByBlackSummarizes() throws {
        let image = try picture { context in
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
        }

        let summary = try #require(OpaquePixelSummary(image))

        let expectedCoverage = 0.5
        #expect(summary.coverage == expectedCoverage)
        #expect(summary.brightness == 0)
        #expect(!summary.isOpaque)
        #expect(!summary.isEmpty)
    }
}
