// Copyright Ryan Francesconi. All Rights Reserved.

#if os(macOS)
    import CoreGraphics
    import Foundation
    import ImageIO
    import SPFKBase
    import SPFKBaseTesting
    import SPFKMetadataImage
    import SPFKTesting
    import SPFKVisualBase
    import Testing
    import UniformTypeIdentifiers

    @testable import SPFKImage

    /// A Photoshop JPEG written by an in-place edit or the converter keeps a resource block Photoshop can read.
    @Suite(.tags(.file, .conversion))
    final class PhotoshopJPEGWriteTests: BinTestCase {
        private typealias Fixtures = PhotoshopJPEGFixtures

        private func fixture(_ name: String = "photoshop.jpg") throws -> URL {
            let url = bin.appending(component: name, directoryHint: .notDirectory)
            try Fixtures.jpeg().write(to: url)
            return url
        }

        /// The block walks with every pad byte in place, and needs no repair.
        private func expectValidBlock(_ url: URL, sourceLocation: SourceLocation = #_sourceLocation) throws {
            let data = try Data(contentsOf: url)
            let resources = try Fixtures.strictResources(data)

            #expect(resources?.map(\.id).contains(0x0404) == true, sourceLocation: sourceLocation)
            #expect(try JPEGFileEdit.repairingPhotoshopResources(in: data) == nil, sourceLocation: sourceLocation)
        }

        /// Every resource as the fixture holds it, except the resolution record.
        private func resourcesOtherThanResolution(_ url: URL) throws -> [Fixtures.Resource]? {
            try Fixtures.strictResources(Data(contentsOf: url))?.filter { $0.id != Fixtures.resolutionInfoID }
        }

        private var fixtureResourcesOtherThanResolution: [Fixtures.Resource] {
            Fixtures.resources.filter { $0.id != Fixtures.resolutionInfoID }
        }

        // MARK: - In place

        @Test func setResolutionWritesPhotoshopsRecordAndKeepsTheBlock() throws {
            let source = try fixture()
            let destination = bin.appending(component: "resolution.jpg", directoryHint: .notDirectory)

            try ResolutionEdit.rewriteFile(source: source, destination: destination, resolution: 300)

            try expectValidBlock(destination)
            #expect(try resourcesOtherThanResolution(destination) == fixtureResourcesOtherThanResolution)
            #expect(try Fixtures.resolutionInfo(Data(contentsOf: destination)) == 300)
            #expect(ResolutionFixtures.resolution(of: destination).width == 300)
            #expect(try Fixtures.scan(Data(contentsOf: source)) == Fixtures.scan(Data(contentsOf: destination)))
        }

        @Test func rotateKeepsTheBlockAsItWas() throws {
            let source = try fixture()
            let destination = bin.appending(component: "rotated.jpg", directoryHint: .notDirectory)

            try OrientationEdit.right.rewriteFile(source: source, destination: destination)

            try expectValidBlock(destination)
            #expect(try Fixtures.strictResources(Data(contentsOf: destination)) == Fixtures.resources)
            #expect(try ResolutionCopyFixtures.properties(destination)[kCGImagePropertyOrientation as String] as? Int == 6)
            #expect(try Fixtures.scan(Data(contentsOf: source)) == Fixtures.scan(Data(contentsOf: destination)))
        }

        // MARK: - Converter

        private func convert(
            _ input: URL,
            format: UTType = .jpeg,
            sizeLimit: ImageSizeLimit? = nil,
            resolution: Double? = nil,
            metadata: ImageMetadataCopyScheme = .copyAll,
            keepsInputType: Bool = false,
            overlayXMP: String? = nil
        ) async throws -> URL {
            let output = bin.appending(component: "converted-\(UUID().uuidString).jpg", directoryHint: .notDirectory)
            let options = ImageConversionOptions(
                format: format.identifier, quality: 0.5, sizeLimit: sizeLimit, resolution: resolution, metadata: metadata,
                keepsInputType: keepsInputType
            )

            return try await ImageFormatConverter(
                source: ImageConversionSource(input: input, output: output, options: options, overlayXMP: overlayXMP)
            ).convert().output
        }

        /// The copy route: Copy All edits the input's bytes; Except Location and an overlay take ImageIO's copy, repaired.
        @Test(arguments: [ImageMetadataCopyScheme.copyAll, .copyAllExceptLocation])
        func aResolutionCopyKeepsTheBlockAndSetsPhotoshopsRecord(metadata: ImageMetadataCopyScheme) async throws {
            let input = try fixture()
            let output = try await convert(input, resolution: 300, metadata: metadata, keepsInputType: true)

            try expectValidBlock(output)
            #expect(try Fixtures.strictResources(Data(contentsOf: output))?.map(\.id).contains(0x0FA0) == true)
            #expect(try Fixtures.resolutionInfo(Data(contentsOf: output)) == 300)
            #expect(ResolutionFixtures.resolution(of: output).width == 300)
            #expect(try Fixtures.scan(Data(contentsOf: input)) == Fixtures.scan(Data(contentsOf: output)))

            if metadata == .copyAll {
                #expect(try resourcesOtherThanResolution(output) == fixtureResourcesOtherThanResolution)
            }
        }

        @Test func aResolutionCopyWithAnOverlayKeepsTheBlockAndSetsPhotoshopsRecord() async throws {
            let input = try fixture()
            let overlay = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
            <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"><xmp:Rating>4</xmp:Rating>\
            </rdf:Description></rdf:RDF></x:xmpmeta>
            """

            let output = try await convert(input, resolution: 300, keepsInputType: true, overlayXMP: overlay)
            let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
            let metadata = try #require(CGImageSourceCopyMetadataAtIndex(source, 0, nil))

            try expectValidBlock(output)
            #expect(CGImageMetadataCopyStringValueWithPath(metadata, nil, "xmp:Rating" as CFString) as String? == "4")
            #expect(try Fixtures.resolutionInfo(Data(contentsOf: output)) == 300)
            #expect(try Fixtures.scan(Data(contentsOf: input)) == Fixtures.scan(Data(contentsOf: output)))
        }

        /// A re-encode into JPEG, with and without a resolution.
        @Test(arguments: [nil, 300.0])
        func aTranscodeKeepsAValidBlock(resolution: Double?) async throws {
            let output = try await convert(try fixture(), resolution: resolution)
            try expectValidBlock(output)
        }

        @Test func aResizeKeepsAValidBlock() async throws {
            let output = try await convert(try fixture(), sizeLimit: .longEdge(pixels: 32))
            try expectValidBlock(output)
        }
    }
#endif
