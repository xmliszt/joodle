import SwiftData
import SwiftUI
import Testing
@testable import Joodle

struct StickerPictureTests {
  private let corner = [PathData(points: [CGPoint(x: 20, y: 60), CGPoint(x: 50, y: 60)])]
  private let crossing = [
    PathData(points: [CGPoint(x: 40, y: 171), CGPoint(x: 300, y: 171)]),
    PathData(points: [CGPoint(x: 171, y: 40), CGPoint(x: 171, y: 300)]),
    PathData(points: [CGPoint(x: 250, y: 250)]),
  ]

  private func source(_ lines: [PathData], photo link: PhotoLink? = PhotoLink(role: .kept)) throws -> StickerSource {
    var lines = lines
    lines[0].photo = link
    let doodle = Doodle(drawingData: try JSONEncoder().encode(lines))
    return try #require(StickerSource(doodles: [doodle], index: 0, ink: .blue, style: .light))
  }

  private func image(color: (_ x: Int, _ y: Int) -> UInt32) throws -> CGImage {
    let side = 408
    var pixels = (0..<(side * side)).map { color($0 % side, $0 / side) | 0xff00_0000 }
    return try pixels.withUnsafeMutableBytes { memory in
      let context = try #require(CGContext(data: memory.baseAddress, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      return try #require(context.makeImage())
    }
  }

  private func jpeg(_ image: CGImage) throws -> Data { try DoodlePhotoJPEG(square: image).data }

  /// Red on top and blue below.
  private func twoColors() throws -> Data { try jpeg(image { _, y in y < 204 ? 0x0000d0 : 0xd00000 }) }

  private func noise() throws -> Data { try jpeg(noiseImage()) }

  private func noiseImage() throws -> CGImage {
    var state: UInt32 = 1
    return try image { _, _ in
      state = state &* 1_664_525 &+ 1_013_904_223
      return state >> 8
    }
  }

  private func pixels(_ image: CGImage) throws -> [UInt8] {
    let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
      bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
    return Array(UnsafeBufferPointer(start: data, count: image.width * image.height * 4))
  }

  private func pixel(_ image: UIImage, x: Int, y: Int) throws -> [UInt8] {
    try #require(image.cgImage).pixel(atX: x, y: y)
  }

  private func frames(_ png: Data) throws -> [CGImage] {
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    return try (0..<CGImageSourceGetCount(source)).map { try #require(CGImageSourceCreateImageAtIndex(source, $0, nil)) }
  }

  private func withStore(_ body: @MainActor (StickerCollection, UserDefaults) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: folder.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: folder.lastPathComponent)
      try? FileManager.default.removeItem(at: folder)
    }
    try await body(StickerCollection(container: folder), preferences)
  }

  @Test(arguments: StickerFinish.allCases)
  func keepsTheWholeSquareAroundALineInTheCorner(finish: StickerFinish) async throws {
    let previews = try await StickerPreviews.render(source(corner), photo: twoColors())
    let image = try #require(previews.images[finish])
    for (x, y) in [(14, 204), (204, 14), (393, 204), (204, 391)] {
      #expect(try pixel(image, x: x, y: y)[3] == 255, "\(x), \(y)")
    }
    for (x, y) in [(13, 13), (394, 13), (4, 204)] {
      #expect(try pixel(image, x: x, y: y)[3] == 0, "\(x), \(y)")
    }
    let top = try pixel(image, x: 330, y: 183), bottom = try pixel(image, x: 330, y: 219)
    #expect(top[0] > top[2] && bottom[2] > bottom[0])
  }

  @Test func outlineBorderIsFourteenPixels() async throws {
    let previews = try await StickerPreviews.render(source(corner), photo: twoColors())
    let image = try #require(previews.images[.outline])
    #expect(try pixel(image, x: 11, y: 150)[3] == 0)
    #expect(try pixel(image, x: 12, y: 150) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 25, y: 150) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 26, y: 150)[2] < 60)
  }

  @Test func eachFinishKeepsItsLookOnAPhoto() async throws {
    let previews = try await StickerPreviews.render(source(corner), photo: jpeg(image { _, _ in 0x646e96 }))
    func color(_ finish: StickerFinish, _ x: Int, _ y: Int) throws -> [Int] {
      try pixel(#require(previews.images[finish]), x: x, y: y).map(Int.init)
    }
    func warmth(_ color: [Int]) -> Int { color[0] - color[2] }
    let photo = try color(.outline, 204, 300)

    #expect(try color(.comic, 204, 19) == [255, 219, 64, 255])
    #expect(try color(.comic, 204, 396) == [39, 22, 41, 255])
    #expect(try warmth(color(.comic, 205, 204)) > warmth(photo) + 10)
    #expect(try color(.comic, 201, 199)[2] < color(.comic, 205, 204)[2] - 30)

    #expect(try warmth(color(.puffy, 204, 388)) > 120)
    #expect(try color(.puffy, 120, 60)[2] > photo[2] + 40)
    #expect(try warmth(color(.puffy, 204, 370)) > warmth(photo) + 20)

    #expect(try color(.shiny, 60, 19) != [255, 255, 255, 255])
    #expect(try color(.shiny, 100, 300)[2] > photo[2] + 40)
    #expect(try color(.shiny, 183, 175)[0] > Int(pixel(previews.foil, x: 183, y: 175)[0]) + 30)
  }

  /// The photo of a sticker with its lines in blue.
  private func finished(_ source: StickerSource, photo: Data) throws -> CGImage {
    let drawing = try #require(PhotoDrawing(source.drawingData))
    let picture = try #require(drawing.picture(jpeg: photo, pixels: 384, lineWidth: 5))
    let area = CGRect(x: 0, y: 0, width: 384, height: 384)
    return try #require(StickerRenderer.imageRenderer.image { output in
      UIImage(cgImage: picture.photo).draw(in: area)
      UIImage(cgImage: picture.lines).withTintColor(.blue).draw(in: area)
    }.cgImage)
  }

  @Test(arguments: StickerFinish.allCases)
  func theLinesOnAPhotoHaveTheLightShadeInDarkMode(finish: StickerFinish) async throws {
    let shades = UIColor { $0.userInterfaceStyle == .dark ? .green : .red }
    let doodle = Doodle(drawingData: try source(crossing).drawingData)
    let source = try #require(StickerSource(doodles: [doodle], index: 0, ink: shades, style: .dark))
    let photo = try jpeg(image { _, _ in 0x646464 })
    let line = try await pixel(#require(StickerPreviews.render(source, photo: photo).images[finish]), x: 204, y: 260)
    #expect(line[0] > line[1])
  }

  @Test func drawsTheLinesAsOnTheFinishedPicture() async throws {
    let source = try source(crossing), photo = try twoColors()
    let picture = try finished(source, photo: photo)
    let sticker = try #require(try await StickerPreviews.render(source, photo: photo).images[.original]?.cgImage)
    let inside = CGRect(x: 100, y: 100, width: 250, height: 250)
    let shown = try pixels(#require(sticker.cropping(to: inside)))
    let expected = try pixels(#require(picture.cropping(to: inside.offsetBy(dx: -12, dy: -12))))
    #expect(zip(shown, expected).allSatisfy { abs(Int($0) - Int($1)) <= 8 })
  }

  @Test(arguments: [nil, Data([0])])
  func aMissingOrBrokenPhotoLeavesTheStickerOfTheLines(photo: Data?) async throws {
    let missing = try await StickerPreviews.render(source(crossing), photo: photo)
    let plain = try await StickerPreviews.render(source(crossing, photo: nil))
    #expect(!missing.holdsPhoto)
    for finish in StickerFinish.allCases {
      #expect(missing.images[finish]?.pngData() == plain.images[finish]?.pngData())
    }
  }

  @Test func onlyAKeptPhotoReachesASticker() async throws {
    let store = try DoodlePhotoTests().store()
    let context = ModelContext(store)
    let photo = try twoColors()
    let kept = PhotoLink(role: .kept), traced = PhotoLink(role: .traced)
    for link in [kept, traced] {
      context.insert(DoodlePhoto(photoID: link.photoID, imageData: photo, createdAt: .now, role: link.role.rawValue))
    }
    try context.save()
    #expect(try await StickerPreviews.render(source(corner, photo: kept), in: store).holdsPhoto)
    #expect(try await source(corner, photo: traced).photo(in: store) == nil)
    #expect(try await !StickerPreviews.render(source(corner, photo: traced), photo: photo).holdsPhoto)
  }

  @Test(arguments: StickerFinish.allCases)
  func aReplayAddsLinesToAPhotoThatStandsStill(finish: StickerFinish) async throws {
    let source = try source(crossing), photo = try twoColors()
    let still = try #require(try await StickerPreviews.render(source, photo: photo).images[finish]?.cgImage)
    let animation = try await StickerAnimation.render(source, photo: photo, finish: finish)
    let frames = try frames(animation.png).map(pixels)
    try #require(frames.count == 3)
    #expect(try zip(frames[2], pixels(still)).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
    let changed = stride(from: 0, to: frames[0].count, by: 4).filter { index in
      (0..<3).contains { abs(Int(frames[0][index + $0]) - Int(frames[1][index + $0])) > 2 }
    }
    let columns = changed.map { $0 / 4 % 408 }
    #expect(changed.count > 1000)
    #expect(try #require(columns.max()) - #require(columns.min()) < 12)
  }

  @Test func aLargeReplayIsTriedAgainAt300Pixels() async throws {
    let source = try source(crossing), photo = try twoColors()
    let full = try await StickerAnimation.render(source, photo: photo, finish: .outline)
    let smaller = try await StickerAnimation.render(source, photo: photo, finish: .outline, byteLimit: full.png.count)
    #expect(smaller.png.count < full.png.count)
    let frame = try #require(frames(smaller.png).last)
    #expect(frame.width == 300)
    let sky = try pixel(UIImage(cgImage: frame), x: 240, y: 60)
    #expect(sky[0] > 150 && sky[3] == 255)
    await #expect(throws: StickerAnimation.Failure.tooComplex) {
      try await StickerAnimation.render(source, photo: photo, finish: .outline, byteLimit: 1000)
    }
  }

  @Test func aStillOverTheLimitIsSavedAt300PixelsWithItsPhoto() async throws {
    let image = try UIImage(cgImage: noiseImage())
    #expect(try #require(image.pngData()).count >= 500_000)
    try await withStore { store, preferences in
      let sticker = try store.add(image, finish: .original, preferences: preferences)
      let data = try Data(contentsOf: store.url(for: sticker))
      #expect(data.count < 500_000)
      let saved = try #require(UIImage(data: data))
      #expect(saved.cgImage?.width == 300)
      #expect(try pixel(saved, x: 150, y: 150)[3] == 255)
    }
  }

  @Test func aReplayOfABusyPhotoStaysAtFullSize() async throws {
    let line = [PathData(points: [CGPoint(x: 40, y: 171), CGPoint(x: 300, y: 171)])]
    let png = try await StickerAnimation.render(source(line), photo: noise(), finish: .original).png
    let frames = try frames(png)
    #expect(frames.count == 12 && frames[0].width == 408)
  }

  @Test func aLineOverTheRoundedEdgeKeepsTheEdgeSmooth() async throws {
    let lines = [corner[0], PathData(points: [CGPoint(x: 0, y: 40), CGPoint(x: 40, y: 0)])]
    let png = try await StickerAnimation.render(source(lines), photo: twoColors(), finish: .original).png
    let frames = try frames(png).map(pixels)
    let edges = zip(frames[0], frames[1]).enumerated().filter { $0.offset % 4 == 3 }
    #expect(edges.allSatisfy { $0.element.1 == $0.element.0 || $0.element.1 == 255 })
  }

  @Test func aLineDrawnTwiceKeepsBothFrames() async throws {
    let png = try await StickerAnimation.render(source(corner + corner), photo: twoColors(), finish: .original).png
    #expect(try frames(png).count == 2)
  }

  @Test func theBookTakesTheStillShineOffAPhoto() async throws {
    let source = try source(corner), photo = try twoColors()
    let previews = try await StickerPreviews.render(source, photo: photo)
    #expect(previews.mask === StickerPicture.reflectionMask)
    let url = FileManager.default.temporaryDirectory.appending(path: SavedSticker(finish: .shiny, number: 1).filename)
    defer { try? FileManager.default.removeItem(at: url) }
    try #require(previews.images[.shiny]?.pngData()).write(to: url)
    let poster = try #require(await StickerPoster.load(url: url, finish: .shiny))
    #expect(poster.holdsPhoto)
    #expect(try zip(pixels(#require(poster.image.cgImage)), pixels(#require(previews.foil.cgImage)))
      .allSatisfy { abs(Int($0) - Int($1)) <= 4 })
    #expect(poster.reflectionMask === StickerPicture.reflectionMask.cgImage)

    try await StickerAnimation.render(source, photo: photo, finish: .shiny).png.write(to: url)
    let replay = try await StickerFrameDecoder().frames(for: url)
    #expect(replay.count == 12)
    #expect(replay.first?.image.cgImage?.width == 209)
    #expect(replay.allSatisfy { $0.reflectionMask === StickerPicture.reflectionMask.cgImage })
  }

  @Test func aPhotoKeepsItsShineWhenTheBookIsStill() async throws {
    await MainActor.run {
      let tile = StickerBookPreview.Tile()
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
      window.addSubview(tile)
      let mask = StickerPicture.reflectionMask.cgImage
      tile.setReflection(mask: mask, moving: false)
      #expect(tile.reflectionMask == nil)
      tile.holdsPhoto = true
      tile.setReflection(mask: mask, moving: true)
      #expect(tile.samples != nil)
      #expect(tile.art.layer.sublayers?.last?.contents == nil)
      tile.setReflection(mask: mask, moving: false)
      #expect(tile.samples == nil)
      #expect(tile.art.layer.sublayers?.isEmpty == false)
      tile.reflectionMask = nil
    }
  }

  @Test(arguments: [StickerFinish.original, .shiny], [408, 300, 256])
  func tellsAPhotoFromTheWidestLines(finish: StickerFinish, side: Int) async throws {
    func reduced(_ previews: StickerPreviews) throws -> CGImage {
      let image = try #require(previews.images[finish]?.cgImage)
      let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
      return try #require(context.makeImage())
    }
    let box = [CGPoint(x: 0, y: 0), CGPoint(x: 342, y: 0), CGPoint(x: 342, y: 342), CGPoint(x: 0, y: 342), .zero]
    let widest = [PathData(points: box)]
    #expect(try await !StickerPicture.holdsPhoto(reduced(StickerPreviews.render(source(widest, photo: nil)))))
    #expect(try await StickerPicture.holdsPhoto(reduced(StickerPreviews.render(source(widest), photo: twoColors()))))
  }

  @Test func anOriginalPhotoReplayHasNoShineInTheBook() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: SavedSticker(finish: .original, number: 1).filename)
    defer { try? FileManager.default.removeItem(at: url) }
    try await StickerAnimation.render(source(crossing), photo: twoColors(), finish: .original).png.write(to: url)
    #expect(try await StickerFrameDecoder().frames(for: url).allSatisfy { $0.reflectionMask == nil })
  }

  @Test func onlyAnOriginalOrShinyPosterHoldsAPhoto() async throws {
    let box = [CGPoint(x: 0, y: 0), CGPoint(x: 342, y: 0), CGPoint(x: 342, y: 342), CGPoint(x: 0, y: 342), .zero]
    let previews = try await StickerPreviews.render(source([PathData(points: box)], photo: nil))
    let image = try #require(previews.images[.outline]?.cgImage)
    #expect(StickerPicture.holdsPhoto(image))
    #expect(try !#require(StickerPoster(finish: .outline, frameCount: 1) { _ in image }).holdsPhoto)
  }

  @Test func anOriginalPhotoHasNoContrastEdge() {
    let black = Color.black.resolve(in: EnvironmentValues())
    #expect(StickerPreview.edge(ink: black, holdsPhoto: false, dark: true) == .white)
    #expect(StickerPreview.edge(ink: black, holdsPhoto: true, dark: true) == .clear)
  }

  @Test func anOriginalPhotoHasNoContrastBacking() async throws {
    let image = try #require(try await StickerPreviews.render(source(corner), photo: twoColors()).images[.original]?.cgImage)
    let poster = try #require(StickerPoster(finish: .original, frameCount: 1) { _ in image })
    #expect(poster.backing == nil)
  }

  @Test func aStickerVideoKeepsTheGrayAroundThePhoto() async throws {
    let animation = try await StickerAnimation.render(source(crossing), photo: twoColors(), finish: .original)
    try await withStore { store, preferences in
      let sticker = try store.add(animation, preferences: preferences)
      nonisolated(unsafe) var corners: [UInt8] = [], centers: [UInt8] = []
      let share = try await StickerShare.prepare(sticker, from: store, animated: true) { buffer in
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return }
        corners.append(base[0])
        centers.append(base[CVPixelBufferGetBytesPerRow(buffer) * 100 + 100 * 4 + 2])
      }
      defer { share.finish() }
      #expect(corners == [140, 140, 140])
      #expect(centers.allSatisfy { $0 > 180 })
    }
  }
}

extension StickerPreviews {
  /// Draw all finishes of a doodle without a photo.
  static func render(_ source: StickerSource) async throws -> StickerPreviews {
    try await render(source, photo: nil)
  }
}
