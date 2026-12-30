import CryptoKit
import SwiftUI

@MainActor @Observable
final class StickerBookPosters: Identifiable {
  private let limit = StickerPages.capacity * 6
  @ObservationIgnored private var recent: [(URL, StickerPoster)] = []
  private var removed: [String: StickerPack.Revision] = [:]

  func isRemoved(_ item: StickerBookItem) -> Bool {
    removed[item.sticker.filename] == item.revision
  }

  func remove(_ item: StickerBookItem, from collection: StickerCollection, in pack: StickerPack,
    preferences: UserDefaults = .standard) throws {
    let url = collection.url(for: item.sticker)
    guard pack.revision(for: item.sticker) == item.revision,
      StickerFile(item.sticker, at: url)?.modified == item.revision.modified,
      try SHA256.hash(data: Data(contentsOf: url)) == item.revision.digest
    else { throw CocoaError(.fileReadUnknown) }
    try collection.remove(item.sticker, preferences: preferences)
    removed[item.sticker.filename] = item.revision
  }

  func refreshed(from old: StickerPack, to pack: StickerPack, in collection: StickerCollection) -> StickerBookPosters {
    let next = StickerBookPosters()
    for sticker in pack.savedStickers {
      guard let revision = pack.revision(for: sticker) else { continue }
      if removed[sticker.filename] == revision { next.removed[sticker.filename] = revision }
      let url = collection.url(for: sticker)
      if old.revision(for: sticker) == revision, let poster = poster(for: url) { next.store(poster, for: url) }
    }
    return next
  }

  func poster(for url: URL) -> StickerPoster? {
    guard let index = recent.firstIndex(where: { $0.0 == url }) else { return nil }
    let entry = recent.remove(at: index)
    recent.append(entry)
    return entry.1
  }

  func store(_ poster: StickerPoster, for url: URL) {
    recent.removeAll { $0.0 == url }
    recent.append((url, poster))
    if recent.count > limit { recent.removeFirst() }
  }
}

struct StickerThumbnail: View {
  let url: URL
  let item: StickerBookItem
  let retryID: Int
  let cache: StickerBookPosters
  let playback: StickerBookPlayback
  let animated: Bool
  let page: Int
  let shredder: StickerShredder
  let onLoad: (Bool) -> Void
  @State private var poster: StickerPoster?
  @State private var failed = false

  var body: some View {
    Color.clear
      .overlay {
        if let poster = poster ?? cache.poster(for: url) {
          Group {
            let playing = playback.pages.contains(page)
            if animated && playing {
              StickerLoop(poster: poster, url: url, item: item, decoder: playback.decoder, shredder: shredder)
            } else {
              StickerBookPreview(item: item, image: poster.image, darkBacking: poster.backing == .black,
                shredder: shredder, reflectionMask: poster.reflectionMask, holdsPhoto: poster.holdsPhoto, playing: playing)
            }
          }
          .padding(4)
        } else if failed {
          VStack {
            Image(systemName: "exclamationmark.triangle")
            Label("Delete", systemImage: "trash")
              .font(.subheadline)
              .foregroundStyle(.red)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ProgressView()
        }
      }
      .task(id: retryID) {
        guard poster == nil else { return }
        if let cached = cache.poster(for: url) {
          poster = cached
          return
        }
        failed = false
        let result = await StickerPoster.load(url: url, finish: item.sticker.finish)
        guard !Task.isCancelled else { return }
        if let result { cache.store(result, for: url) }
        poster = result
        failed = result == nil
        onLoad(result != nil)
      }
  }
}

struct StickerPoster {
  private(set) var image: UIImage
  let backing: Color?
  /// If `true`, this Original or Shiny sticker holds a photo.
  let holdsPhoto: Bool
  private(set) var reflectionMask: CGImage?

  @concurrent
  static func load(url: URL, finish: StickerFinish) async -> StickerPoster? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    var poster = StickerPoster(finish: finish, frameCount: CGImageSourceGetCount(source)) { index in
      let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
      guard let image = CGImageSourceCreateImageAtIndex(source, index, options),
        CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
      else { return nil }
      return image
    }
    if finish == .shiny, let frame = poster?.image.cgImage {
      if poster?.holdsPhoto == true {
        if let picture = StickerPicture.withoutReflection(frame) {
          poster?.image = UIImage(cgImage: picture)
          poster?.reflectionMask = StickerPicture.reflectionMask.cgImage
        }
      } else {
        poster?.reflectionMask = reflectionMask(for: frame)
      }
    }
    return poster
  }

  static func reflectionMask(for frame: CGImage) -> CGImage? {
    let side = frame.width
    guard side == frame.height, side <= StickerRenderer.side,
      let foil = StickerRenderer.reflectedFoil.cgImage,
      let difference = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let mask = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
      let colors = difference.data?.assumingMemoryBound(to: UInt8.self),
      let alpha = mask.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    difference.draw(frame, in: bounds)
    difference.setBlendMode(.difference)
    difference.interpolationQuality = .high
    difference.draw(foil, in: bounds)
    for index in 0..<(side * side) {
      let offset = index * 4
      alpha[index] = max(colors[offset], colors[offset + 1], colors[offset + 2]) <= 3 ? 255 : 0
    }
    return mask.makeImage()
  }

  init?(finish: StickerFinish, frameCount: Int, frameAt: (Int) -> CGImage?) {
    guard frameCount > 0 else { return nil }
    for index in frameCount == 1 ? [0] : [frameCount - 1, 0] {
      guard let frame = frameAt(index), let ink = Self.visibleColor(frame) else { continue }
      image = UIImage(cgImage: frame)
      holdsPhoto = (finish == .original || finish == .shiny) && StickerPicture.holdsPhoto(frame)
      backing = finish == .original && !holdsPhoto ? StickerPreview.foreground(for: ink) : nil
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

@MainActor @Observable
final class StickerBookPlayback {
  var pages = 0..<0
  let decoder = StickerFrameDecoder()
}

actor StickerFrameDecoder {
  struct Frame {
    let image: UIImage
    let delay: Duration
    let reflectionMask: CGImage?
  }

  func frames(for url: URL) throws -> [Frame] {
    try Task.checkCancellation()
    let movie = try StickerMovie(data: Data(contentsOf: url))
    let bytesPerFrame = 2 * 1024 * 1024 / movie.delays.count
    let shiny = SavedSticker(url: url)?.finish == .shiny
    let holdsPhoto = try shiny && StickerPicture.holdsPhoto(movie.frame(at: 0))
    let side = min(256, Int(sqrt(Double(bytesPerFrame / (shiny && !holdsPhoto ? 5 : 4)))))
    return try movie.delays.enumerated().map { index, delay in
      try autoreleasepool {
        let frame = try movie.frame(at: index)
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
          bytesPerRow: 4 * side, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileReadCorruptFile) }
        context.interpolationQuality = .high
        context.draw(frame, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let image = context.makeImage(), let shown = holdsPhoto ? StickerPicture.withoutReflection(image) : image
        else { throw CocoaError(.fileReadCorruptFile) }
        let mask = holdsPhoto ? StickerPicture.reflectionMask.cgImage : shiny ? StickerPoster.reflectionMask(for: image) : nil
        return Frame(image: UIImage(cgImage: shown), delay: .seconds(delay), reflectionMask: mask)
      }
    }
  }
}

private struct StickerLoop: View {
  let poster: StickerPoster
  let url: URL
  let item: StickerBookItem
  let decoder: StickerFrameDecoder
  let shredder: StickerShredder
  @State private var frames: [StickerFrameDecoder.Frame] = []
  @State private var index = 0
  @State private var paused = false

  var body: some View {
    let frame = frames.isEmpty ? nil : frames[index]
    StickerBookPreview(item: item, image: frame?.image ?? poster.image,
      darkBacking: poster.backing == .black, shredder: shredder, paused: $paused,
      reflectionMask: frame == nil ? poster.reflectionMask : frame?.reflectionMask, holdsPhoto: poster.holdsPhoto)
      .task(id: paused) {
        guard !paused else { return }
        if frames.isEmpty {
          guard let decoded = try? await decoder.frames(for: url), !decoded.isEmpty, !Task.isCancelled else { return }
          frames = decoded
        }
        var deadline = ContinuousClock.now
        while !Task.isCancelled {
          deadline = max(deadline + frames[index].delay, .now)
          do { try await Task.sleep(until: deadline, clock: .continuous) }
          catch { return }
          guard !paused, !Task.isCancelled else { return }
          index = (index + 1) % frames.count
        }
      }
  }
}
