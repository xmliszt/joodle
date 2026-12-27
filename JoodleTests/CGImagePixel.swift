//
//  CGImagePixel.swift
//  JoodleTests
//

import CoreGraphics
import Testing

extension CGImage {
  /// Return the red, green, blue and alpha bytes of one pixel, counted from the top left.
  func pixel(atX x: Int, y: Int) throws -> [UInt8] {
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
      data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(self, in: CGRect(x: -x, y: y + 1 - height, width: width, height: height))
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return (0..<4).map { bytes[$0] }
  }
}
