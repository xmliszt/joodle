import CoreGraphics
import Foundation

/// A kept photo with the white outline of its lines, and the lines as a mask to fill with any color.
struct PhotoPicture {
  let photo: CGImage
  let lines: CGImage
  var calendarBorder: PhotoBorder?
}

extension PhotoDrawing {
  func picture(jpeg: Data, pixels: Int, cornerRadius: CGFloat = 0, lineWidth: CGFloat) -> PhotoPicture? {
    guard let photo = render(jpeg: jpeg, pixels: pixels, cornerRadius: cornerRadius, outlining: lineWidth),
          let lines = self.lines(pixels: pixels, cornerRadius: cornerRadius, lineWidth: lineWidth) else { return nil }
    return PhotoPicture(photo: photo, lines: lines)
  }
}
