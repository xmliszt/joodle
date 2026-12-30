//
//  CGImagePixel.swift
//  JoodleTests
//

import CoreGraphics
import Foundation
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

  /// Return the brightness of each pixel in `area`.
  func brightness(in area: CGRect) throws -> [UInt8] {
    let context = try #require(CGContext(
      data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8, bytesPerRow: Int(area.width),
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.draw(try #require(cropping(to: area)), in: CGRect(origin: .zero, size: area.size))
    return Array(try Data(bytes: #require(context.data), count: Int(area.width * area.height)))
  }
}
