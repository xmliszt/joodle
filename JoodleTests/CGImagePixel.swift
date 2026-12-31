//
//  CGImagePixel.swift
//  JoodleTests
//

import SwiftUI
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

  /// Return the red, green, blue and alpha bytes of every pixel, row by row from the top.
  func bytes() throws -> [UInt8] {
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
    return Array(UnsafeRawBufferPointer(start: try #require(context.data), count: width * height * 4))
  }

  /// Count the pixels that match `rgb` within 3 levels a channel.
  func pixelCount(of rgb: [Int]) throws -> Int {
    let bytes = try bytes()
    return (0..<width * height).count { pixel in
      (0..<3).allSatisfy { abs(Int(bytes[pixel * 4 + $0]) - rgb[$0]) <= 3 }
    }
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

extension Color {
  /// The red, green and blue bytes of the light shade.
  var lightBytes: [UInt8] {
    var (red, green, blue) = (CGFloat.zero, CGFloat.zero, CGFloat.zero)
    UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
      .getRed(&red, green: &green, blue: &blue, alpha: nil)
    return [red, green, blue].map { UInt8(($0 * 255).rounded()) }
  }
}
