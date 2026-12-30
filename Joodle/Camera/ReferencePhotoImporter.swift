//
//  ReferencePhotoImporter.swift
//  Joodle
//
//  Turns raw image data picked from the user's album into a tracing-reference
//  backdrop, matching what a live capture produces: an upright, centre-cropped,
//  downsampled square.
//

import CoreGraphics
import ImageIO
import UIKit

enum ReferencePhotoImporter {
  static let maxPixelDimension = 1024
  static let keptSide = 2048

  /// Loads `data` into a backdrop-ready square, off the main thread. A nil
  /// `data` (the picker transfer failed) is just a failed import, so it passes
  /// straight through as nil rather than making every caller pre-check.
  ///
  /// The decode has to stay off-main: this used to run `UIImage(data:)` through
  /// two full-resolution `UIGraphicsImageRenderer` passes on the main actor —
  /// one to bake in the EXIF orientation, one to crop — which for a 12MP shot
  /// meant a 48MB bitmap followed by a 36MB one (and ~4x that for 48MP),
  /// freezing the canvas for as long as it took.
  static func squareReference(from data: Data?, keepPhotos: Bool = false) async -> UIImage? {
    guard let data else { return nil }
    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: decodeSquare(from: data, keepPhotos: keepPhotos))
      }
    }
  }

  /// Synchronous decode. Stateless and CPU-only, so it can run on any queue —
  /// call it OFF the main thread.
  ///
  /// ImageIO subsamples and applies the orientation transform in the same pass.
  private static func decodeSquare(from data: Data, keepPhotos: Bool) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    var limit = maxPixelDimension
    if keepPhotos {
      guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            min(width, height) > 0 else { return nil }
      // ImageIO limits the long edge, while the square uses the short one.
      let long = max(width, height)
      let scale = min(1, Double(keptSide) / Double(min(width, height)))
      limit = Int(ceil(min(Double(keptSide * 2), Double(long) * scale)))
    }
    let options: [CFString: Any] = [
      // Always resample the full image: an embedded EXIF thumbnail would be
      // far too small and soft to trace against.
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: limit,
    ]
    guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      return nil
    }
    let side = min(scaled.width, scaled.height, keptSide)
    guard side > 0 else { return nil }
    let cropRect = CGRect(
      x: (scaled.width - side) / 2,
      y: (scaled.height - side) / 2,
      width: side,
      height: side
    )
    guard let cropped = scaled.cropping(to: cropRect) else { return nil }
    let opaque = [CGImageAlphaInfo.none, .noneSkipLast, .noneSkipFirst].contains(cropped.alphaInfo)
    if keepPhotos, scaled.width != scaled.height || !opaque {
      guard let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return nil }
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: side, height: side))
      context.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
      guard let square = context.makeImage() else { return nil }
      return UIImage(cgImage: square)
    }
    // Already upright thanks to `kCGImageSourceCreateThumbnailWithTransform`,
    // and in pixels, so the backdrop's `scaledToFill` sees the square as-is.
    return UIImage(cgImage: cropped, scale: 1, orientation: .up)
  }
}
