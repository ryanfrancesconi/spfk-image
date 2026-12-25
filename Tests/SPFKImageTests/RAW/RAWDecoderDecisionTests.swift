// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

import CoreGraphics
import CoreImage
import Foundation
import SPFKTesting
import Testing

@testable import SPFKImage

/// Whether a RAW file can be developed, decided from what `CIRAWFilter` reports for it.
@Suite(.tags(.rawDevelop))
struct RAWDecoderDecisionTests {
    private let versions: [CIRAWDecoderVersion] = [.version7, .version8]
    private let size = CGSize(width: 7728, height: 5152)
    private let extent = CGRect(x: 0, y: 0, width: 5152, height: 7728)

    @Test func aFileOfferingOnlyTheNoneVersionAndNoSizeHasNoDecoder() {
        #expect(!RAWDevelop.hasDecoder(versions: [CIRAWDecoderVersion.none], nativeSize: .zero, outputExtent: nil))
    }

    @Test func aFileWithVersionsAndASizeButNoOutputHasNoDecoder() {
        #expect(!RAWDevelop.hasDecoder(versions: versions, nativeSize: size, outputExtent: nil))
    }

    @Test(arguments: [
        CGRect.zero,
        CGRect.null,
        CGRect.infinite,
        CGRect(x: 0, y: 0, width: 5152, height: 0),
        CGRect(x: 0, y: 0, width: 0, height: 7728),
    ])
    func anUnusableOutputExtentHasNoDecoder(extent: CGRect) {
        #expect(!RAWDevelop.hasDecoder(versions: versions, nativeSize: size, outputExtent: extent))
    }

    @Test(arguments: [CGSize(width: 0, height: 5152), CGSize(width: 7728, height: 0)])
    func aZeroSidedNativeSizeHasNoDecoder(nativeSize: CGSize) {
        #expect(!RAWDevelop.hasDecoder(versions: versions, nativeSize: nativeSize, outputExtent: extent))
    }

    @Test func aFileThatDevelopsHasADecoder() {
        #expect(RAWDevelop.hasDecoder(versions: versions, nativeSize: size, outputExtent: extent))
    }
}
