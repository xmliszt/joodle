import CoreGraphics
import Foundation
import zlib

/// An animated PNG that stores the first frame whole and then only the pixels that change.
/// ImageIO stores every frame whole, so a few frames of a photo pass the size limit.
struct PictureAnimation {
  private var png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
  private var sequence: UInt32 = 0

  static func encode(_ frames: [(image: CGImage, delay: Double)]) throws -> Data? {
    guard let side = frames.first?.image.width else { return nil }
    var file = PictureAnimation()
    file.append("IHDR", bytes(UInt32(side)) + bytes(UInt32(side)) + Data([8, 6, 0, 0, 0]))
    file.append("sRGB", Data([0]))
    file.append("acTL", bytes(UInt32(frames.count)) + bytes(UInt32(0)))
    var shown: [UInt32] = []
    for (index, frame) in frames.enumerated() {
      try Task.checkCancellation()
      guard let next = pixels(of: frame.image) else { return nil }
      let patch = index == 0 ? Patch(whole: next, side: side) : Patch(from: shown, to: next, side: side)
      guard let compressed = patch.compressed(filtered: index == 0) else { return nil }
      file.appendControl(for: patch, delay: frame.delay, over: index > 0)
      if index == 0 {
        file.append("IDAT", compressed)
      } else {
        file.append("fdAT", bytes(file.nextSequence()) + compressed)
      }
      patch.apply(to: &shown)
    }
    file.append("IEND", Data())
    return file.png
  }

  private mutating func nextSequence() -> UInt32 {
    defer { sequence += 1 }
    return sequence
  }

  private mutating func appendControl(for patch: Patch, delay: Double, over: Bool) {
    var control = Self.bytes(nextSequence())
    for value in [patch.width, patch.height, patch.x, patch.y] { control += Self.bytes(UInt32(value)) }
    control += Self.bytes(UInt16((delay * 1000).rounded())) + Self.bytes(UInt16(1000))
    append("fcTL", control + Data([0, over ? 1 : 0]))
  }

  private mutating func append(_ name: String, _ content: Data) {
    let chunk = Data(name.utf8) + content
    let checksum = chunk.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count)) }
    png += Self.bytes(UInt32(content.count)) + chunk + Self.bytes(UInt32(checksum))
  }

  private static func bytes(_ value: some FixedWidthInteger) -> Data {
    withUnsafeBytes(of: value.bigEndian) { Data($0) }
  }

  private static func pixels(of image: CGImage) -> [UInt32]? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    var pixels = [UInt32](repeating: 0, count: image.width * image.height)
    let drawn = pixels.withUnsafeMutableBytes { memory in
      guard let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.setBlendMode(.copy)
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    return drawn ? pixels : nil
  }

  /// The smallest rectangle around the changed pixels. Pixels in it that stay are transparent.
  private struct Patch {
    var x = 0, y = 0, width = 1, height = 1
    private let side: Int
    private var pixels: [UInt32] = [0]

    init(whole: [UInt32], side: Int) {
      self.side = side
      width = side
      height = side
      pixels = whole
    }

    init(from old: [UInt32], to new: [UInt32], side: Int) {
      self.side = side
      var left = side, right = -1, top = side, bottom = -1
      func changed(_ index: Int) -> Bool {
        // Drawing over a half transparent corner pixel would add to it, so it keeps its first color.
        old[index] != new[index] && new[index].bigEndian & 255 == 255
      }
      for index in new.indices where changed(index) {
        left = min(left, index % side)
        right = max(right, index % side)
        top = min(top, index / side)
        bottom = max(bottom, index / side)
      }
      guard right >= left else { return }
      let columns = left...right, rows = top...bottom
      (x, y, width, height) = (left, top, columns.count, rows.count)
      pixels = rows.flatMap { row in
        columns.map { column in changed(row * side + column) ? new[row * side + column] : 0 }
      }
    }

    func apply(to shown: inout [UInt32]) {
      guard !shown.isEmpty else {
        shown = pixels
        return
      }
      for index in pixels.indices where pixels[index] != 0 {
        shown[(y + index / width) * side + x + index % width] = pixels[index]
      }
    }

    func compressed(filtered: Bool) -> Data? {
      var rows = [UInt8]()
      rows.reserveCapacity((width * 4 + 1) * height)
      var above = [UInt8](repeating: 0, count: width * 4)
      for row in 0..<height {
        var line = [UInt8]()
        line.reserveCapacity(width * 4)
        for pixel in pixels[(row * width)..<((row + 1) * width)] { Self.append(pixel, to: &line) }
        if filtered {
          rows.append(contentsOf: Self.filter(line, above: above))
        } else {
          rows.append(0)
          rows.append(contentsOf: line)
        }
        above = line
      }
      var size = compressBound(uLong(rows.count))
      var output = Data(count: Int(size))
      let status = output.withUnsafeMutableBytes {
        compress2($0.bindMemory(to: UInt8.self).baseAddress, &size, rows, uLong(rows.count), Z_BEST_COMPRESSION)
      }
      return status == Z_OK ? output.prefix(Int(size)) : nil
    }

    /// Add a pixel to a row with its color not multiplied by alpha, as PNG stores it.
    private static func append(_ pixel: UInt32, to line: inout [UInt8]) {
      withUnsafeBytes(of: pixel) { bytes in
        let alpha = Int(bytes[3])
        guard alpha > 0, alpha < 255 else { return line.append(contentsOf: bytes) }
        for color in bytes.prefix(3) { line.append(UInt8(min(255, (Int(color) * 255 + alpha / 2) / alpha))) }
        line.append(bytes[3])
      }
    }

    /// Return the row in the PNG filter with the smallest differences.
    private static func filter(_ line: [UInt8], above: [UInt8]) -> [UInt8] {
      let candidates: [(UInt8, (Int, Int, Int) -> Int)] = [
        (0, { _, _, _ in 0 }), (1, { left, _, _ in left }), (2, { _, up, _ in up }),
        (3, { left, up, _ in (left + up) / 2 }),
        (4, { left, up, corner in
          let distance = (abs(up - corner), abs(left - corner), abs(left + up - 2 * corner))
          return distance.0 <= distance.1 && distance.0 <= distance.2 ? left : distance.1 <= distance.2 ? up : corner
        }),
      ]
      let rows = candidates.map { type, predict in
        [type] + line.indices.map { index in
          let left = index < 4 ? 0 : Int(line[index - 4]), corner = index < 4 ? 0 : Int(above[index - 4])
          return line[index] &- UInt8(predict(left, Int(above[index]), corner))
        }
      }
      return rows.min { cost($0) < cost($1) } ?? [0] + line
    }

    private static func cost(_ row: [UInt8]) -> Int {
      row.dropFirst().reduce(0) { $0 + abs(Int(Int8(bitPattern: $1))) }
    }
  }
}
