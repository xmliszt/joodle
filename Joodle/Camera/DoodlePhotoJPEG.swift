import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DoodlePhotoJPEG {
  private static let maximumSide = 2048
  let data: Data

  static func isImage(_ bytes: Data) -> Bool {
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: 1,
      kCGImageSourceShouldCacheImmediately: true
    ] as CFDictionary
    // ImageIO can report a complete thumbnail even when half the JPEG is missing.
    guard bytes.suffix(2) == Data([0xff, 0xd9]),
          let source = CGImageSourceCreateWithData(bytes as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          max(width, height) <= maximumSide else { return false }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options) != nil
  }

  /// Encode the upright square before the canvas applies its transform.
  init(square: CGImage) throws {
    let side = min(square.width, Self.maximumSide)
    let bytes = NSMutableData()
    guard square.width == square.height, let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    context.interpolationQuality = .high
    context.draw(square, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.48] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    data = bytes as Data
  }
}
