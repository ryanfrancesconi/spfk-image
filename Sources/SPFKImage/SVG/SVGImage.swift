// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-image

#if os(macOS)
    import AppKit
    import UniformTypeIdentifiers

    /// Rasterizes SVG files, which ImageIO cannot read, through `NSImage`.
    ///
    /// Filtered elements and `<foreignObject>` are not drawn, and gzip-compressed `.svgz` is not
    /// read at all. Nor is a file whose references loop or multiply past a bound.
    public enum SVGImage {
        /// Whether `url` names an SVG this type can read. `.svgz` resolves to the same type but
        /// `NSImage` cannot open it, so it is excluded.
        public static func isSVG(_ url: URL) -> Bool {
            let pathExtension = url.pathExtension.lowercased()

            guard pathExtension != "svgz",
                  let type = UTType(filenameExtension: pathExtension)
            else { return false }

            return type.conforms(to: .svg)
        }

        /// The document's size in its own units -- SVG user units, PDF points -- or `nil` when it
        /// cannot be read or has no extent.
        public static func intrinsicSize(of url: URL) -> CGSize? {
            autoreleasepool {
                guard let image = image(at: url) else { return nil }
                return size(of: image)
            }
        }

        /// Renders `url`, or any other file `NSImage` reads, aspect-fit so its long edge is
        /// `maxPixelSize`, on a transparent sRGB background. Safe to call concurrently.
        public static func render(url: URL, maxPixelSize: Int) -> CGImage? {
            guard maxPixelSize > 0 else { return nil }

            return autoreleasepool {
                guard let image = image(at: url),
                      let size = size(of: image),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
                else { return nil }

                let scale = CGFloat(maxPixelSize) / max(size.width, size.height)
                let width = max(1, Int((size.width * scale).rounded()))
                let height = max(1, Int((size.height * scale).rounded()))

                guard let context = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return nil }

                // A context per call: `NSGraphicsContext.current` is per thread.
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
                NSGraphicsContext.restoreGraphicsState()

                return context.makeImage()
            }
        }

        /// An SVG is read once: the data the scan passed is the data `NSImage` opens.
        private static func image(at url: URL) -> NSImage? {
            guard isSVG(url) else { return NSImage(contentsOf: url) }

            guard let data = try? Data(contentsOf: url),
                  SVGReferenceScan.isSafe(data)
            else { return nil }

            return NSImage(data: data)
        }

        private static func size(of image: NSImage) -> CGSize? {
            let size = image.size

            guard image.isValid,
                  size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0
            else { return nil }

            return size
        }
    }
#endif
