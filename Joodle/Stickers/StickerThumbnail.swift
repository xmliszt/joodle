import SwiftUI

struct StickerThumbnail: View {
  let url: URL
  let finish: StickerFinish
  let retryID: Int
  let onLoad: (Bool) -> Void
  @State private var poster: StickerPoster?
  @State private var failed = false

  var body: some View {
    Color.clear
      .overlay {
        if let poster {
          Image(uiImage: poster.image).resizable().scaledToFit().padding(4)
            .shadow(color: poster.backing == .black ? .black : .clear, radius: 0.8)
            .shadow(color: poster.backing == .black ? .black : .clear, radius: 1.2)
            .shadow(color: .black.opacity(0.24), radius: 2, y: 2)
        } else if failed {
          Image(systemName: "exclamationmark.triangle")
        } else {
          ProgressView()
        }
      }
      .task(id: retryID) {
        guard poster == nil else { return }
        failed = false
        let result = await StickerPoster.load(url: url, finish: finish)
        guard !Task.isCancelled else { return }
        poster = result
        failed = result == nil
        onLoad(result != nil)
      }
  }
}

struct StickerPoster {
  let image: UIImage
  let backing: Color?

  @concurrent
  static func load(url: URL, finish: StickerFinish) async -> StickerPoster? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return StickerPoster(finish: finish, frameCount: CGImageSourceGetCount(source)) { index in
      let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
      guard let image = CGImageSourceCreateImageAtIndex(source, index, options),
        CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
      else { return nil }
      return image
    }
  }

  init?(finish: StickerFinish, frameCount: Int, frameAt: (Int) -> CGImage?) {
    guard frameCount > 0 else { return nil }
    for index in frameCount == 1 ? [0] : [frameCount - 1, 0] {
      guard let frame = frameAt(index), let ink = Self.visibleColor(frame) else { continue }
      image = UIImage(cgImage: frame)
      backing = finish == .original ? StickerPreview.foreground(for: ink) : nil
      return
    }
    return nil
  }

  private static func visibleColor(_ frame: CGImage) -> Color.Resolved? {
    let side = 32
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    context.interpolationQuality = .high
    context.draw(frame, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let index = stride(from: 0, to: side * side * 4, by: 4).max(by: { pixels[$0 + 3] < pixels[$1 + 3] }),
      pixels[index + 3] > 0
    else { return nil }
    let ink = UIColor(red: CGFloat(pixels[index]) / CGFloat(pixels[index + 3]),
      green: CGFloat(pixels[index + 1]) / CGFloat(pixels[index + 3]),
      blue: CGFloat(pixels[index + 2]) / CGFloat(pixels[index + 3]), alpha: 1)
    return Color(uiColor: ink).resolve(in: EnvironmentValues())
  }
}
