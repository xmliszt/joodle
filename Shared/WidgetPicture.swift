import CryptoKit
import Foundation
import ImageIO

/// A kept photo without its lines, which the app writes for the widgets. The value is the side in pixels.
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
    return "\(hash)-\(rawValue)-photo.jpg"
  }

  /// Read the picture of `drawing` for a view that is `pixels` wide.
  ///
  /// WidgetKit asks for the views of a widget several times, and each decoded copy counts toward its 30 MB.
  /// A large view therefore gets the whole picture, not decoded. Phones that need fewer pixels
  /// can refuse an image of that size, so a smaller view gets a scaled copy.
  func image(for drawing: Data, pixels: Int, in directory: URL) -> CGImage? {
    let file = directory.appending(path: name(for: drawing))
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    if pixels > 640 {
      return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: pixels
    ] as CFDictionary
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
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
