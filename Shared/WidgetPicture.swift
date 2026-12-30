import CryptoKit
import Foundation
import ImageIO

/// A kept photo with its lines, which the app writes for the widgets. The value is the side in pixels.
enum WidgetPicture: Int, CaseIterable {
  /// A day of the Week and Month widgets.
  case cell = 128
  /// The only picture of a widget.
  case single = 960

  static func directory(in group: URL) -> URL {
    group.appending(path: "pictures", directoryHint: .isDirectory)
  }

  /// Return the file name, which changes with the drawing.
  func name(for drawing: Data) -> String {
    let hash = SHA256.hash(data: drawing).map { String(format: "%02x", $0) }.joined()
    return "\(hash)-\(rawValue).jpg"
  }

  /// Read the picture of `drawing`, at most `pixels` wide.
  /// - Parameter cache: Holds the decoded pictures. A removed file is not read from it.
  func image(
    for drawing: Data, pixels: Int, in directory: URL, cache: NSCache<NSString, CGImage>? = nil
  ) -> CGImage? {
    let name = name(for: drawing)
    let file = directory.appending(path: name)
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    let key = "\(name) \(pixels)" as NSString
    if let image = cache?.object(forKey: key) { return image }
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: pixels
    ] as CFDictionary
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    cache?.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }

  /// Return the drawn days the Random widget picks from: the first 365 up to today.
  static func randomDays(_ drawnDays: [String], today: String) -> [String] {
    Array(drawnDays.filter { $0 <= today }.sorted().prefix(365))
  }

  /// Return the drawn days a widget with a single picture can show: today and later
  /// for Today and Anniversary, and the days of Random.
  static func singleDays(_ drawnDays: [String], today: String) -> Set<String> {
    Set(drawnDays.filter { $0 >= today }).union(randomDays(drawnDays, today: today))
  }
}
