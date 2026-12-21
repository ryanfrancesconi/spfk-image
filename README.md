# SPFKImage

[![Version](https://img.shields.io/github/v/tag/ryanfrancesconi/spfk-image)](https://github.com/ryanfrancesconi/spfk-image/tags)
[![Swift](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fryanfrancesconi%2Fspfk-image%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/ryanfrancesconi/spfk-image)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fryanfrancesconi%2Fspfk-image%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/ryanfrancesconi/spfk-image)

Image decoding, thumbnails, non-destructive adjustment, orientation edits, comparison and format
conversion over Core Image and ImageIO.

## Features

- Decode, scale and export `CGImage`, and downscaled thumbnails of still images, including SVG and
  PDF-compatible Illustrator files, which ImageIO cannot read
- Non-destructive photo adjustments stored as one Codable value (`ImageAdjustmentDescription`) and
  rendered by `ImageAdjustmentRenderer`, in sections that can each be bypassed:
  - Light: exposure, brilliance, highlights, shadows, brightness, contrast, black and white point
  - Color: saturation, vibrance, temperature, tint and sepia
  - Levels and RGB and per-channel Curves, with a histogram to draw them over
  - Selective Color across six hue bands, Black & White mixed from the same six bands, and Color
    Grading of shadows, midtones and highlights
  - Detail (sharpness, definition, noise reduction), Vignette and Grain
  - White balance from an image's near-gray pixels or a sampled point, and Auto Adjust, which
    balances white and then takes vibrance, highlights, shadows and Levels from Core Image's
    automatic enhancement
  - Wide-gamut and HDR color, and transparency, kept through the chain
- RAW develop through `CIRAWFilter`, with exposure, white balance and noise reduction applied in
  the develop to recover highlights a decoded image has already clipped
- Rotation and flip as a pending edit, written into a file's orientation tag or rendered upright
- How a photo was captured (RAW, HDR, Portrait, Live Photo), read from metadata without decoding
- A flatten that puts a transparent picture on a light or dark background, chosen from its ink
- A disk cache of thumbnails and full-quality images keyed by file URL (`ImageDataStore`)
- A byte fingerprint for exact matches, and a perceptual hash for images that look the same across
  re-encoding and resizing
- Format conversion to a new file (`ImageFormatConverter`), keeping gain maps and a chosen share of
  the source's metadata. It writes the types ImageIO can write, plus any type an `ImageFileEncoder`
  is supplied for, such as [spfk-webp](https://github.com/ryanfrancesconi/spfk-webp) and
  [spfk-jxl](https://github.com/ryanfrancesconi/spfk-jxl).
- Writing a decoded image, such as a video frame, with capture date, location and camera as EXIF
  (`StillImageWriter`), under the same options as a conversion

## Concurrency

Blocking RAW decodes, file renders and conversions wait for a `BlockingCallLimiter` slot; other images decode inline on the calling task.

## About

[Spongefork](https://spongefork.com) is a small software studio in Portland, Oregon. Founded in [1999](https://spongefork.com/history/) by musician and developer [Ryan Francesconi](https://ryanfrancesconi.com/), Spongefork began as a live audio improvisation instrument of the same name. From 2026, it returns as a home for media tools and experiments for anyone curating collections of sound, photos or video. Alongside the apps, Spongefork shares open source components on [GitHub](https://github.com/ryanfrancesconi).
