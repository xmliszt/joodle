import Combine
import Messages
import SwiftUI
import Testing
import UIKit
@testable import Joodle

@MainActor
struct StickerTests {
  private func renderer() throws -> StickerRenderer {
    let strokes = [
      PathData(points: [
        CGPoint(x: 10, y: 10), CGPoint(x: 310, y: 10),
        CGPoint(x: 310, y: 310), CGPoint(x: 10, y: 310), CGPoint(x: 10, y: 10),
      ]),
      PathData(points: [CGPoint(x: 160, y: 85)]),
    ]
    return try StickerRenderer(drawingData: JSONEncoder().encode(strokes), inkColor: .blue)
  }

  private func alpha(_ image: UIImage, x: Int, y: Int) throws -> UInt8 {
    try channel(image, x: x, y: y, offset: 3)
  }

  private func channel(_ image: UIImage, x: Int, y: Int, offset: Int) throws -> UInt8 {
    let pixels = try #require(image.cgImage)
    let pixel = try #require(pixels.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
    let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return try #require(context.data).load(fromByteOffset: offset, as: UInt8.self)
  }

  @Test func preservesOrientationAndTransparency() throws {
    let renderer = try renderer()
    let original = renderer.image(for: .original)
    #expect(try alpha(original, x: 204, y: 117) == 255)
    #expect(try alpha(original, x: 204, y: 291) == 0)
    #expect(try alpha(original, x: 204, y: 204) == 0)
    for finish in StickerFinish.allCases where finish != .original {
      let image = renderer.image(for: finish)
      #expect(try alpha(image, x: 204, y: 204) == 255)
      #expect(try alpha(image, x: 0, y: 0) == 0)
    }
  }

  @Test func fiveDistinctStillStickersAreAcceptedByMessages() throws {
    let renderer = try renderer()
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    #expect(try store.stickers().isEmpty)
    var files = Set<Data>()
    for finish in StickerFinish.allCases {
      let saved = try store.add(renderer.image(for: finish), finish: finish)
      let url = store.url(for: saved)
      let data = try Data(contentsOf: url)
      #expect(data.count < 500_000)
      #expect(UIImage(data: data)?.size == CGSize(width: 408, height: 408))
      let sticker = try MSSticker(contentsOfFileURL: url, localizedDescription: saved.label)
      #expect(sticker.localizedDescription.count <= 150)
      files.insert(data)
    }
    #expect(files.count == 5)
    #expect(try store.stickers().count == 5)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count == 5)
    #expect(renderer.image(for: .shiny, reflection: 0.3).pngData() != renderer.image(for: .shiny).pngData())
  }

  @Test func failuresAndRemovalPreserveOtherStickers() throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    let image = try renderer().image(for: .original)
    let first = try store.add(image, finish: .original)
    let second = try store.add(image, finish: .original)
    try store.remove(second)
    try store.remove(second)
    #expect(throws: (any Error).self) { try store.add(UIImage(), finish: .comic) }
    #expect(throws: (any Error).self) { try StickerCollection(container: nil) }
    #expect(try store.stickers().map(\.id) == [first.id])
    #expect(try Data(contentsOf: store.url(for: first)) == image.pngData())
  }

  @Test func freePageIsSharedByWindowsAndDeletingReopensOneSlot() throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let other = try StickerCollection(container: container)
    let image = try renderer().image(for: .original)
    let legacy = store.directory.appending(path: "\(UUID().uuidString).original.png")
    try #require(image.pngData()).write(to: legacy)
    try Data().write(to: store.directory.appending(path: "ignored.png"))
    for _ in 1..<5 {
      _ = try store.add(image, finish: .original, preferences: preferences, hasPremiumAccess: false)
    }
    let draft = StickerAnimationPreview()
    let mouth = StickerMouth(frame: CGRect(x: 20, y: 40, width: 240, height: 260))
    var changes = 0
    let observer = NotificationCenter.default.publisher(for: .stickerCollectionDidChange).sink { _ in changes += 1 }
    defer { observer.cancel() }
    var limits = 0
    var announcements = 0
    var insertion = StickerInsertion()
    func save(_ trigger: StickerInsertion.Trigger) {
      insertion.save(draft, trigger: trigger, image: image, strokeCount: 2, store: { other },
                     preferences: preferences, hasPremiumAccess: false, onLimit: { limits += 1 },
                     announce: { _ in announcements += 1 })
    }
    func drop(_ point: CGPoint?) {
      insertion.lift(draft)
      insertion.hover(true, reduceMotion: true)
      save(.release(point, mouth))
    }
    var first = StickerInsertion()
    first.save(draft, image: image, store: { store }, preferences: preferences, hasPremiumAccess: false,
               announce: { _ in announcements += 1 })
    save(.add)
    let sixth = try #require(first.addition)
    let full = try store.stickers()
    #expect(full.count == 6 && StickerPages.capacity == 6)
    #expect(limits == 1)
    drop(nil)
    drop(.zero)
    #expect(limits == 1)
    drop(mouth.center())
    save(.add)
    #expect(limits == 3 && announcements == 1 && changes == 1)
    #expect(insertion.phase == .editing && insertion.aperture == .closed && !insertion.failed)
    #expect(insertion.addition == nil && insertion.modified == nil && insertion.selection == nil)
    #expect(try store.stickers().map(\.id) == full.map(\.id))

    try store.remove(sixth, preferences: preferences)
    drop(mouth.center())
    let replacement = try #require(insertion.addition)
    #expect(replacement.number == 6 && replacement.strokeCount(in: preferences) == 2)
    #expect(try store.stickers().count == 6)
    #expect(limits == 3 && announcements == 2 && changes == 3)
  }

  @Test func explicitSaveUsesCurrentAccessAfterUpgradeDowngradeAndRestore() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let images = try await StickerPreviews.render(animationSource(lines))
    let image = try #require(images.images[.comic])
    var draft = StickerAnimationPreview(finish: .comic, enabled: true)
    draft.complete(await draft.check(images.animationDrawing), for: draft.id)
    let animated = try #require(draft.selected)
    var insertion = StickerInsertion()
    var limits = 0
    var announcements = 0
    func save(premium: Bool) -> SavedSticker? {
      insertion.save(draft, image: image, store: { store }, preferences: preferences, hasPremiumAccess: premium,
                     onLimit: { limits += 1 }, announce: { _ in announcements += 1 })
      return insertion.finish()
    }
    for _ in 0..<6 { _ = try #require(save(premium: false)) }
    #expect(save(premium: false) == nil)
    #expect(limits == 1 && !insertion.failed && announcements == 6)
    #expect(try store.stickers().count == 6)
    for _ in 6..<21 { _ = try #require(save(premium: true)) }
    #expect(save(premium: false) == nil)
    #expect(limits == 2 && !insertion.failed && announcements == 21)
    let pack = try await StickerPack().refreshed(from: store)
    #expect(pack.savedStickers.count == 21 && pack.stickers.count == 21)
    let pile = try await StickerPreview.loadPile(store: store)
    #expect(pile.count == 20)
    let oldest = try #require(pack.savedStickers.last)
    #expect(try Data(contentsOf: store.url(for: oldest)) == animated.png)
    for sticker in pack.savedStickers.prefix(15) { try store.remove(sticker, preferences: preferences) }
    #expect(save(premium: false) == nil)
    #expect(try store.stickers().count == 6)
    let restored = try #require(save(premium: true))
    #expect(restored.number == 22 && announcements == 22 && limits == 3)
    #expect(try Data(contentsOf: store.url(for: restored)) == animated.png)
  }

  @Test func numbersSurviveDeletionAndUnreadableEntriesAcrossWindows() throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let image = try renderer().image(for: .original)
    var changes = 0
    let observer = NotificationCenter.default.publisher(for: .stickerCollectionDidChange).sink { _ in changes += 1 }
    defer { observer.cancel() }
    let first = try store.add(image, finish: .original, preferences: preferences)
    let second = try store.add(image, finish: .original, preferences: preferences)
    try store.remove(second, preferences: preferences)
    let other = try StickerCollection(container: container)
    let third = try other.add(image, finish: .original, preferences: preferences)
    #expect(third.number == 3)
    #expect(Set([first.label, second.label, third.label]).count == 3)
    let unavailable = SavedSticker(finish: .original, number: 70)
    try FileManager.default.createDirectory(at: store.url(for: unavailable), withIntermediateDirectories: false)
    #expect(try store.listing().incomplete)
    let next = try store.add(image, finish: .original, preferences: preferences)
    #expect(next.number == 71)
    #expect(throws: (any Error).self) { try store.remove(unavailable, preferences: preferences) }
    #expect(throws: (any Error).self) { try store.add(UIImage(), finish: .original, preferences: preferences) }
    #expect(changes == 5)
    #expect(try other.stickers().first { $0.id == first.id }?.label == first.label)
  }

  @Test func lightOutlineKeepsInkAndWhiteBorderSeparated() throws {
    let stroke = PathData(points: [CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 0)])
    let data = try JSONEncoder().encode([stroke])
    for color in [UIColor.white, .yellow] {
      let renderer = try StickerRenderer(drawingData: data, inkColor: color)
      let original = renderer.image(for: .original)
      let outline = renderer.image(for: .outline)
      #expect(try alpha(original, x: 204, y: 207) == 0)
      for offset in 0...2 {
        let ink = try channel(original, x: 204, y: 204, offset: offset)
        #expect(try channel(outline, x: 204, y: 204, offset: offset) == ink)
        #expect(try channel(outline, x: 204, y: 207, offset: offset) < 150)
        #expect(try channel(outline, x: 204, y: 211, offset: offset) == 255)
      }
    }
    let dark = try StickerRenderer(drawingData: data, inkColor: .blue)
    #expect(try channel(dark.image(for: .outline), x: 204, y: 207, offset: 0) == 255)
  }

  @Test func rejectsEmptyAndCorruptDrawings() {
    for input in ["[]", "[{\"points\":[] }]", "invalid"] {
      #expect(throws: (any Error).self) { try StickerRenderer(drawingData: Data(input.utf8), inkColor: .blue) }
    }
  }

  @Test func selectedDrawingAndInkAreCapturedBeforePresentation() async throws {
    let vertical = PathData(points: [CGPoint(x: 20, y: 20), CGPoint(x: 20, y: 200)])
    let horizontal = PathData(points: [CGPoint(x: 20, y: 20), CGPoint(x: 200, y: 20)])
    var drawings = try [vertical, horizontal].map { Doodle(drawingData: try JSONEncoder().encode([$0])) }
    #expect(StickerSource(doodles: drawings, index: 2, ink: .blue) == nil)
    #expect(StickerSource(doodles: [Doodle(drawingData: Data())], index: 0, ink: .blue) == nil)
    let selected = try #require(StickerSource(doodles: drawings, index: 1, ink: .blue))
    #expect(selected.id == drawings[1].id)
    #expect(selected != StickerSource(doodles: drawings, index: 1, ink: .red))
    drawings[1].drawingData = drawings[0].drawingData
    #expect(selected != StickerSource(doodles: drawings, index: 1, ink: .blue))
    drawings.removeLast()
    let previews = try await StickerPreviews.render(selected)
    let original = try #require(previews.images[.original])
    #expect(try alpha(original, x: 50, y: 204) == 255)
    #expect(try alpha(original, x: 204, y: 50) == 0)
    for finish in [StickerFinish.original, .outline] {
      let image = try #require(previews.images[finish])
      #expect(try channel(image, x: 204, y: 204, offset: 2) == 255)
      #expect(try channel(image, x: 204, y: 204, offset: 0) == 0)
    }
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    let saved = try store.add(original, finish: .original)
    #expect(try store.stickers().map(\.id) == [saved.id])
    #expect(try Data(contentsOf: store.url(for: saved)) == original.pngData())
  }

  @Test func packRefreshReusesValidStickersAndRecoversFromCorruption() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    var pack = try await StickerPack().refreshed(from: store)
    #expect(pack.status == .empty)
    let image = try renderer().image(for: .comic)
    let first = try store.add(image, finish: .comic)
    pack = try await pack.refreshed(from: store)
    let cached = try #require(pack.stickers.first)
    let second = try store.add(image, finish: .comic)
    #expect(first.label != second.label)
    pack = try await pack.refreshed(from: store)
    #expect(pack.status == .loaded)
    #expect(pack.stickers.contains { $0 === cached })
    #expect(Set(pack.stickers.map(\.localizedDescription)) == [first.label, second.label])
    try Data("broken".utf8).write(to: store.url(for: second), options: .atomic)
    pack = try await pack.refreshed(from: store)
    #expect(pack.status == .partial)
    #expect(pack.savedStickers.map(\.id) == [first.id])
    #expect(pack.stickers.map(\.localizedDescription) == [first.label])
    try store.remove(first)
    pack = try await pack.refreshed(from: store)
    #expect(pack.status == .failed)
    #expect(pack.savedStickers.isEmpty)
    #expect(pack.stickers.isEmpty)
    try image.pngData()?.write(to: store.url(for: second), options: .atomic)
    pack = try await pack.refreshed(from: store)
    #expect(pack.stickers.map(\.localizedDescription) == [second.label])
    #expect(pack.savedStickers.map(\.id) == [second.id])
    try store.remove(second)
    pack = try await pack.refreshed(from: store)
    #expect(pack.status == .empty)
    try FileManager.default.removeItem(at: store.directory)
    await #expect(throws: (any Error).self) { try await pack.refreshed(from: store) }
  }

  @Test func failedRemovalCanBeRetriedWithoutTouchingOtherFiles() throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    let image = try renderer().image(for: .shiny)
    let first = try store.add(image, finish: .shiny)
    let latest = try store.add(image, finish: .shiny)
    let file = store.url(for: latest)
    let backup = container.appending(path: "backup")
    try FileManager.default.moveItem(at: file, to: backup)
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try store.remove(latest) }
    #expect(FileManager.default.fileExists(atPath: file.path))
    try FileManager.default.removeItem(at: file)
    try FileManager.default.moveItem(at: backup, to: file)
    try store.remove(latest)
    try store.remove(latest)
    #expect(try store.stickers().map(\.id) == [first.id])
    #expect(try Data(contentsOf: store.url(for: first)) == image.pngData())
  }

  @Test func tiltTracksBothAxesInScreenCoordinates() {
    let portrait = StickerTilt(x: 0.3, y: -0.8, z: -0.5).reflection(in: .portrait)
    #expect(portrait == StickerTilt(x: 0.8, y: 0.3, z: -0.5).reflection(in: .landscapeLeft))
    #expect(portrait == StickerTilt(x: -0.8, y: -0.3, z: -0.5).reflection(in: .landscapeRight))
    #expect(portrait == StickerTilt(x: -0.3, y: 0.8, z: -0.5).reflection(in: .portraitUpsideDown))
    #expect(portrait != StickerTilt(x: -0.3, y: -0.8, z: -0.5).reflection(in: .portrait))
    let forward = StickerTilt(x: 0, y: -0.8, z: 0.6).reflection(in: .portrait)
    let backward = StickerTilt(x: 0, y: -0.8, z: -0.6).reflection(in: .portrait)
    #expect(forward != backward)
  }

  @Test func combinedTiltsContinueToMoveTheReflection() {
    for direction in [1.0, -1.0] {
      let first = StickerTilt(x: 0.8 * direction, y: 0.6 * direction, z: 0)
      let second = StickerTilt(x: 0.8 * direction, y: 0.36 * direction, z: -0.48 * direction)
      let shift = second.reflection(in: .portrait)
      #expect(direction * shift > direction * first.reflection(in: .portrait))
      #expect(abs(shift) < 0.55)
    }
  }

  @Test func buttonTitleContrastAcrossThemes() {
    for scheme in [ColorScheme.dark, .light] {
      var environment = EnvironmentValues()
      environment.colorScheme = scheme
      for theme in ThemeColor.allCases {
        let fill = StickerPreview.buttonFill(for: theme).resolve(in: environment)
        #expect(fill == theme.color.resolve(in: environment))
        let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
        let foreground = StickerPreview.foreground(for: fill)
        let contrast = foreground == .white ? 1.05 / (0.05 + luminance) : (luminance + 0.05) / 0.05
        #expect(contrast >= 4.5)
      }
    }
  }

  private func animationSource(_ strokes: [PathData]) throws -> StickerSource {
    let selected = Doodle(drawingData: try JSONEncoder().encode(strokes))
    let other = Doodle(drawingData: try JSONEncoder().encode([PathData(points: [.zero])]))
    return try #require(StickerSource(doodles: [other, selected], index: 1, ink: .blue))
  }

  private var lines: [PathData] {
    [0, 300, 150].map { y in
      PathData(points: [CGPoint(x: 0, y: y), CGPoint(x: 300, y: y)])
    }
  }

  @Test func animatedFinishesPreserveOrderTransparencyAndBounds() async throws {
    let source = try animationSource(lines)
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    for finish in StickerFinish.allCases {
      let animation = try await StickerAnimation.render(source, finish: finish)
      let file = try store.add(animation, preferences: preferences)
      #expect(file.strokeCount(in: preferences) == 3)
      let url = store.url(for: file)
      let data = try Data(contentsOf: url)
      #expect(data == animation.png)
      #expect(data.count < 500_000)
      #expect(data.range(of: Data("acTL".utf8)) != nil)
      let decoded = try #require(CGImageSourceCreateWithData(data as CFData, nil))
      #expect(CGImageSourceGetCount(decoded) == 3)
      for index in 0..<3 {
        let frame = try #require(CGImageSourceCreateImageAtIndex(decoded, index, nil))
        let image = UIImage(cgImage: frame)
        #expect(image.size == CGSize(width: 408, height: 408))
        #expect(try alpha(image, x: 0, y: 0) == 0)
        #expect(try alpha(image, x: 204, y: 31) == 255)
        #expect(try alpha(image, x: 204, y: 377) == (index >= 1 ? 255 : 0))
        #expect(try alpha(image, x: 204, y: 204) == (index >= 2 ? 255 : 0))
      }
      let sticker = try MSSticker(contentsOfFileURL: url, localizedDescription: file.label)
      #expect(sticker.imageFileURL == url)
    }
  }

  @Test func pileThumbnailIncludesTheLastAnimatedStroke() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let animation = try await StickerAnimation.render(animationSource(lines), finish: .original)
    _ = try store.add(animation, preferences: preferences)
    let pile = try await StickerPreview.loadPile(store: store)
    let image = try #require(pile.first?.poster.image)
    #expect(image.size == CGSize(width: 256, height: 256))
    #expect(try alpha(image, x: 128, y: 19) > 200)
    #expect(try alpha(image, x: 128, y: 236) > 200)
    #expect(try alpha(image, x: 128, y: 128) > 200)
    #expect(try alpha(image, x: 128, y: 64) == 0)
  }

  @Test func mixedPackSharesOnlySelectedBytesAndSurvivesRemoval() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let legacy = store.directory.appending(path: "\(UUID().uuidString).comic.png")
    let still = try #require(try renderer().image(for: .comic).pngData())
    try still.write(to: legacy)
    let existing = try #require(SavedSticker(url: legacy))
    let source = try animationSource(lines)
    let animation = try await StickerAnimation.render(source, finish: .outline)
    let added = try store.add(animation, preferences: preferences)
    #expect(added.number == 1)
    let pack = try await StickerPack().refreshed(from: store)
    #expect(pack.status == .loaded)
    #expect(Set(pack.stickers.map(\.localizedDescription)) == [existing.label, added.label])
    #expect(!pack.isAnimated(existing))
    #expect(pack.isAnimated(added))
    let poster = try #require(await StickerPoster.load(url: store.url(for: added), finish: added.finish))
    #expect(try alpha(poster.image, x: 204, y: 204) == 255)
    let stillShare = try await StickerShare.prepare(existing, from: store, animated: pack.isAnimated(existing))
    #expect(try Data(contentsOf: stillShare.url) == still)
    let animatedShare = try await StickerShare.prepare(added, from: store, animated: pack.isAnimated(added))
    let attachment = animatedShare.url
    #expect(attachment.lastPathComponent == "Joodle.mp4")
    let movie = try Data(contentsOf: attachment)
    #expect(movie.dropFirst(4).prefix(4) == Data("ftyp".utf8))
    #expect(attachment != stillShare.url)
    try store.remove(added, preferences: preferences)
    #expect(try Data(contentsOf: attachment) == movie)
    #expect(try Data(contentsOf: legacy) == still)
    await #expect(throws: (any Error).self) {
      try await StickerShare.prepare(added, from: store, animated: pack.isAnimated(added))
    }
    let updated = try await pack.refreshed(from: store)
    #expect(updated.savedStickers.map(\.id) == [existing.id])
    var reportedError: Error?
    let controller = animatedShare.activityController { reportedError = $0 }
    _ = animatedShare.activityViewController(controller, itemForActivityType: .copyToPasteboard)
    animatedShare.dismissIfUnused()
    #expect(try Data(contentsOf: attachment) == movie)
    controller.completionWithItemsHandler?(.copyToPasteboard, false, nil, CocoaError(.fileReadUnknown))
    #expect(reportedError != nil)
    #expect(!FileManager.default.fileExists(atPath: attachment.path))
    animatedShare.finish()
    #expect(!FileManager.default.fileExists(atPath: animatedShare.url.path))
    #expect(try Data(contentsOf: stillShare.url) == still)
    _ = stillShare.activityViewController(controller, itemForActivityType: nil)
    stillShare.dismissIfUnused()
    #expect(!FileManager.default.fileExists(atPath: stillShare.url.path))
    #expect(try Data(contentsOf: legacy) == still)
  }

  @Test func stagingPrunesOnlyExpiredAttachmentsFromPriorSessions() throws {
    let files = FileManager.default
    let container = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    let sticker = SavedSticker(finish: .original, number: 1)
    let data = try #require(try renderer().image(for: .original).pngData())
    try data.write(to: store.url(for: sticker))
    let active = try StickerShare(sticker, from: store, temporaryDirectory: container)
    let root = active.url.deletingLastPathComponent().deletingLastPathComponent()
    func priorAttachment() throws -> URL {
      let folder = root.appending(path: "\(UUID().uuidString).\(UUID().uuidString)")
      try files.createDirectory(at: folder, withIntermediateDirectories: false)
      let url = folder.appending(path: "Joodle.png")
      try data.write(to: url)
      return url
    }
    let abandoned = try priorAttachment()
    let recent = try priorAttachment()
    let unrelated = abandoned.deletingLastPathComponent().appending(path: "Other.png")
    try data.write(to: unrelated)
    for url in [abandoned, active.url, unrelated, store.url(for: sticker)] {
      try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-48 * 60 * 60)], ofItemAtPath: url.path)
    }
    let next = try StickerShare(sticker, from: store, temporaryDirectory: container)
    #expect(!files.fileExists(atPath: abandoned.path))
    for url in [recent, active.url, unrelated, next.url, store.url(for: sticker)] {
      #expect(try Data(contentsOf: url) == data)
    }
    next.finish()
    active.finish()
  }

  @Test func posterRevisionFollowsOnlyChangesToItsFile() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    let sticker = SavedSticker(finish: .original, number: 1)
    let url = store.url(for: sticker)
    let data = try #require(try renderer().image(for: .original).pngData())
    try data.write(to: url)
    let first = try await StickerPack().refreshed(from: store)
    let revision = try #require(first.modifiedDate(for: sticker))
    try data.write(to: store.url(for: SavedSticker(finish: .original, number: 2)))
    let unchanged = try await first.refreshed(from: store)
    #expect(unchanged.modifiedDate(for: sticker) == revision)
    let animation = try await StickerAnimation.render(animationSource(lines), finish: .original)
    try animation.png.write(to: url)
    try FileManager.default.setAttributes([.modificationDate: revision.addingTimeInterval(5)], ofItemAtPath: url.path)
    let changed = try await unchanged.refreshed(from: store)
    #expect(changed.modifiedDate(for: sticker) != revision)
    #expect(changed.isAnimated(sticker))
  }

  @Test func animationIsBoundedCancellableAndCanRecover() async throws {
    let oversized = try animationSource(Array(repeating: lines[0], count: 257))
    await #expect(throws: StickerAnimation.Failure.tooComplex) {
      try await StickerAnimation.render(oversized, finish: .shiny)
    }
    let dot = try animationSource([PathData(points: [.zero])])
    await #expect(throws: StickerAnimation.Failure.noMovement) {
      try await StickerAnimation.render(dot, finish: .original)
    }
    let preview = StickerAnimationPreview()
    let result = await preview.check(try StickerRenderer.Drawing(dot))
    #expect(throws: StickerAnimation.Failure.noMovement) { try result.get() }
    let source = try animationSource([lines[0]])
    let cancelled = Task { try await StickerAnimation.render(source, finish: .shiny) }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let animation = try await StickerAnimation.render(source, finish: .original)
    #expect(animation.frameCount == 12)
    let playback = try #require(StickerAnimation.Playback(animation))
    let first = try #require(await playback.frame(at: 0))
    let last = try #require(await playback.frame(at: animation.frameCount - 1))
    #expect(try alpha(first, x: 40, y: 204) == 255)
    #expect(try alpha(first, x: 350, y: 204) == 0)
    #expect(try alpha(last, x: 350, y: 204) == 255)
  }

  @Test func previewPreservesStrokeVisibilityAfterAStall() {
    let animation = StickerAnimation(finish: .original, strokeCount: 36, frameCount: 36, png: Data())
    let scheduled = ContinuousClock.now
    let onTime = animation.nextFrameDeadline(after: 1, scheduled: scheduled, now: scheduled + .milliseconds(5))
    #expect(onTime == scheduled + .milliseconds(50))
    let late = scheduled + .milliseconds(100)
    let resumed = animation.nextFrameDeadline(after: 2, scheduled: scheduled, now: late)
    #expect(resumed == late + .milliseconds(50))
  }

  @Test func thirteenStrokesAppearIndividuallyInPreviewAndAPNG() async throws {
    let strokes = (0..<13).map { index in
      PathData(points: [CGPoint(x: 120, y: index * 25), CGPoint(x: 180, y: index * 25)])
    }
    let source = try animationSource(strokes)
    let animation = try await StickerAnimation.render(source, finish: .original)
    let decoded = try #require(CGImageSourceCreateWithData(animation.png as CFData, nil))
    try #require(CGImageSourceGetCount(decoded) == strokes.count)
    try #require(animation.frameCount == strokes.count)
    let playback = try #require(StickerAnimation.Playback(animation))
    let properties = try #require(CGImageSourceCopyProperties(decoded, nil) as? [String: Any])
    let png = try #require(properties[kCGImagePropertyPNGDictionary as String] as? [String: Any])
    #expect(png[kCGImagePropertyAPNGLoopCount as String] as? Int == 0)
    for index in strokes.indices {
      let properties = try #require(CGImageSourceCopyPropertiesAtIndex(decoded, index, nil) as? [String: Any])
      let png = try #require(properties[kCGImagePropertyPNGDictionary as String] as? [String: Any])
      let delay = try #require(png[kCGImagePropertyAPNGDelayTime as String] as? Double)
      let expected = index == strokes.count - 1 ? 1.2 : 1.8 / Double(strokes.count)
      let now = ContinuousClock.now
      #expect(animation.nextFrameDeadline(after: index, scheduled: nil, now: now) == now + .seconds(expected))
      #expect(abs(delay - expected) < 0.002)
      let frame = try #require(CGImageSourceCreateImageAtIndex(decoded, index, nil))
      let preview = try #require(await playback.frame(at: index))
      for image in [preview, UIImage(cgImage: frame)] {
        for line in strokes.indices {
          let y = 204 + (line - 6) * 25 * 352 / 305
          #expect(try alpha(image, x: 204, y: y) == (line <= index ? 255 : 0))
        }
      }
    }
  }

  @Test func smallerAPNGKeepsEveryStrokeAndRespectsExclusiveByteLimit() async throws {
    let source = try animationSource(lines)
    let full = try await StickerAnimation.render(source, finish: .shiny)
    let reduced = try await StickerAnimation.render(source, finish: .shiny, byteLimit: full.png.count)
    #expect(reduced.png.count < full.png.count)
    let decoded = try #require(CGImageSourceCreateWithData(reduced.png as CFData, nil))
    try #require(CGImageSourceGetCount(decoded) == lines.count)
    try #require(reduced.frameCount == lines.count)
    let playback = try #require(StickerAnimation.Playback(reduced))
    for index in lines.indices {
      let frame = try #require(CGImageSourceCreateImageAtIndex(decoded, index, nil))
      let preview = try #require(await playback.frame(at: index))
      for image in [preview, UIImage(cgImage: frame)] {
        #expect(image.size == CGSize(width: 300, height: 300))
        #expect(try alpha(image, x: 0, y: 0) == 0)
        #expect(try alpha(image, x: 150, y: 23) == 255)
        #expect(try alpha(image, x: 150, y: 277) == (index >= 1 ? 255 : 0))
        #expect(try alpha(image, x: 150, y: 150) == (index >= 2 ? 255 : 0))
      }
    }
    let accepted = try await StickerAnimation.render(source, finish: .shiny, byteLimit: reduced.png.count + 1)
    #expect(accepted.png.count == reduced.png.count)
    await #expect(throws: StickerAnimation.Failure.tooComplex) {
      try await StickerAnimation.render(source, finish: .shiny, byteLimit: reduced.png.count)
    }
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let sticker = try store.add(reduced, preferences: preferences)
    let pack = try await StickerPack().refreshed(from: store)
    #expect(pack.stickers.first?.imageFileURL == store.url(for: sticker))
    #expect(pack.isAnimated(sticker))
  }

  @Test func excessiveAnimationInputCanStillBeRenderedAsAStill() async throws {
    let many = try animationSource(Array(repeating: lines[0], count: StickerAnimation.maximumStrokes + 1))
    let dense = try animationSource([PathData(points: Array(repeating: .zero, count: 24_001))])
    for source in [many, dense] {
      await #expect(throws: StickerAnimation.Failure.tooComplex) {
        try await StickerAnimation.render(source, finish: .original)
      }
    }
    let previews = try await StickerPreviews.render(many)
    let preview = StickerAnimationPreview()
    let result = await preview.check(previews.animationDrawing)
    #expect(throws: StickerAnimation.Failure.tooComplex) { try result.get() }
    #expect(previews.images.count == StickerFinish.allCases.count)
    #expect(previews.strokeCount == StickerAnimation.maximumStrokes + 1)
    #expect(previews.animationDrawing == nil)
  }

  @Test func animationAcceptsExactlyTwoMillionSourceBytes() async throws {
    let data = try JSONEncoder().encode(lines)
    func paddedSource(bytes: Int) throws -> StickerSource {
      let padded = Doodle(drawingData: data + Data(repeating: 32, count: bytes - data.count))
      return try #require(StickerSource(doodles: [padded], index: 0, ink: .blue))
    }
    let accepted = try await StickerAnimation.render(paddedSource(bytes: 2_000_000), finish: .original)
    #expect(accepted.frameCount == lines.count)
    await #expect(throws: StickerAnimation.Failure.tooComplex) {
      try await StickerAnimation.render(paddedSource(bytes: 2_000_001), finish: .original)
    }
  }

  @Test func preflightReusesTheSelectedAPNGAndRespectsMotionAtOptIn() async throws {
    let source = try animationSource(lines)
    var preview = StickerAnimationPreview(finish: .shiny)
    #expect(preview.selected == nil)
    let result = await preview.check(try StickerRenderer.Drawing(source))
    let animation = try result.get()
    preview.complete(result, for: preview.id)
    #expect(!preview.enabled)
    #expect(!preview.shouldAutoplay(visible: true, reduceMotion: false, scenePhase: .active))
    preview.enabled = true
    #expect(preview.selected?.png == animation.png)
    #expect(!preview.shouldAutoplay(visible: true, reduceMotion: true, scenePhase: .active))
    #expect(!preview.shouldAutoplay(visible: true, reduceMotion: false, scenePhase: .inactive))
    #expect(!preview.shouldAutoplay(visible: false, reduceMotion: false, scenePhase: .active))
    #expect(preview.addHint == "Adds an animated sticker")
    #expect(preview.shouldAutoplay(visible: true, reduceMotion: false, scenePhase: .active))
    preview.enabled = false
    #expect(preview.selected == nil)
    preview.enabled = true
    #expect(preview.selected?.png == animation.png)
  }

  @Test func pendingStillAddKeepsItsFinishAndFormatAfterAnimationBecomesReady() async throws {
    let source = try animationSource([PathData(points: []), lines[0], PathData(points: [])])
    let stills = try await StickerPreviews.render(source)
    #expect(stills.strokeCount == 1)
    let image = try #require(stills.images[.outline])
    var preview = StickerAnimationPreview()
    let original = await preview.check(stills.animationDrawing)
    preview.complete(original, for: preview.id)
    preview.enabled = true
    #expect(preview.ready)
    preview.select(.outline)
    let pending = preview
    #expect(pending.addHint == "Adds a still sticker")
    #expect(pending.selected == nil)
    let result = await preview.check(stills.animationDrawing)
    preview.complete(result, for: preview.id)
    #expect(preview.ready)
    #expect(preview.addHint == "Adds an animated sticker")

    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let still = try pending.add(image, strokeCount: stills.strokeCount, to: store, preferences: preferences)
    #expect(still.finish == .outline)
    let data = try Data(contentsOf: store.url(for: still))
    #expect(data == image.pngData())
    let decoded = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceGetCount(decoded) == 1)
    let animated = try preview.add(image, to: store, preferences: preferences)
    #expect(animated.finish == .outline)
    #expect(try result.get().frameCount == 12)
    #expect(still.strokeCount(in: preferences) == 1)
    #expect(animated.strokeCount(in: preferences) == 1)
    #expect(try Data(contentsOf: store.url(for: animated)) == result.get().png)
  }

  @Test func revisitingFinishesReusesAPNGsAndLimitsButRetriesEncodingFailures() async throws {
    let source = try animationSource(lines)
    var preview = StickerAnimationPreview()
    let original = await preview.check(try StickerRenderer.Drawing(source))
    preview.complete(original, for: preview.id)
    preview.enabled = true
    let first = preview.id
    preview.select(.shiny)
    let superseded = preview.id
    preview.select(.original)
    preview.complete(.failure(.tooComplex), for: superseded)
    #expect(preview.id != first)
    #expect(try preview.selected?.png == original.get().png)
    preview.select(.shiny)
    #expect(preview.eligibility == nil)
    preview.complete(.failure(.tooComplex), for: preview.id)
    let rejected = preview.id
    #expect(throws: StickerAnimation.Failure.tooComplex) { try preview.eligibility?.get() }
    preview.select(.shiny)
    #expect(preview.id == rejected)
    preview.select(.comic)
    preview.complete(.failure(.encoding), for: preview.id)
    preview.select(.shiny)
    #expect(preview.id != rejected)
    #expect(throws: StickerAnimation.Failure.tooComplex) { try preview.eligibility?.get() }
    preview.select(.comic)
    #expect(preview.eligibility == nil)
  }

  @Test func onlyTheCurrentRequestCanEnableAnimationOrApplyALimit() async throws {
    let source = try animationSource(lines)
    let original = StickerAnimationPreview()
    let result = await original.check(try StickerRenderer.Drawing(source))
    var shiny = StickerAnimationPreview(finish: .shiny, enabled: true)
    shiny.complete(result, for: shiny.id)
    #expect(shiny.eligibility == nil)
    var current = StickerAnimationPreview(enabled: true)
    current.complete(.failure(.tooComplex), for: shiny.id)
    current.complete(result, for: original.id)
    #expect(current.eligibility == nil)
    #expect(current.addHint == "Adds a still sticker")
    #expect(current.selected == nil)
    current.complete(result, for: current.id)
    #expect(current.ready)
    var replacement = StickerAnimationPreview()
    replacement.complete(result, for: current.id)
    #expect(replacement.eligibility == nil)
    #expect(replacement.selected == nil)
  }

  @Test func cancelledPreflightCannotPublishASuccessOrFailure() async throws {
    let source = try animationSource(lines)
    let preview = StickerAnimationPreview()
    let result = await preview.check(try StickerRenderer.Drawing(source))
    let cancelled = Task {
      var current = preview
      current.complete(result, for: current.id)
      current.complete(.failure(.tooComplex), for: current.id)
      return current
    }
    cancelled.cancel()
    let current = await cancelled.value
    #expect(current.eligibility == nil)
  }

  @Test func preflightRejectsOversizedShinyButKeepsOriginalAndStill() async throws {
    let strokes = (0..<36).map { index in
      PathData(points: [CGPoint(x: 0, y: index * 9), CGPoint(x: 300, y: index * 9)])
    }
    let source = try animationSource(strokes)
    let still = try await StickerPreviews.render(source)
    let original = StickerAnimationPreview()
    let supported = await original.check(still.animationDrawing)
    #expect(try supported.get().frameCount == strokes.count)
    var shiny = StickerAnimationPreview(finish: .shiny, enabled: true)
    let result = await shiny.check(still.animationDrawing)
    #expect(throws: StickerAnimation.Failure.tooComplex) { try result.get() }
    shiny.complete(result, for: shiny.id)
    #expect(!shiny.enabled)
    #expect(shiny.addHint == "Adds a still sticker")
    #expect(shiny.selected == nil)
    let image = try #require(still.images[.shiny])
    #expect(try #require(image.pngData()).count < 500_000)
  }

  @Test func posterFallsBackToFirstFrameAndContrastsWithOriginalInk() throws {
    let data = try JSONEncoder().encode(lines)
    let white = try StickerRenderer(drawingData: data, inkColor: .white).image(for: .original)
    let black = try StickerRenderer(drawingData: data, inkColor: .black).image(for: .original)
    let fallback = try #require(StickerPoster(finish: .original, frameCount: 3) { $0 == 0 ? white.cgImage : nil })
    #expect(fallback.backing == .black)
    #expect(fallback.image.pngData() == white.pngData())
    let complete = try #require(StickerPoster(finish: .original, frameCount: 3) { $0 == 2 ? black.cgImage : white.cgImage })
    #expect(complete.backing == .white)
    #expect(complete.image.pngData() == black.pngData())
    let blank = UIGraphicsImageRenderer(size: white.size).image { _ in }
    let damaged = try #require(StickerPoster(finish: .shiny, frameCount: 2) { $0 == 1 ? blank.cgImage : black.cgImage })
    #expect(damaged.image.pngData() == black.pngData())
    #expect(StickerPoster(finish: .original, frameCount: 3) { _ in nil } == nil)
    #expect(StickerPoster(finish: .shiny, frameCount: 2) { _ in blank.cgImage } == nil)
  }

  @Test func bookClampsAfterDeletionAndAlignsToSpreads() {
    let empty = StickerPages(stickers: 0, page: 3, spread: false)
    #expect(empty.first == 0)
    #expect(empty.previous == nil)
    #expect(empty.next == nil)
    let last = StickerPages(stickers: 13, page: 2, spread: true)
    #expect(last.previous == 0)
    #expect(last.next == nil)
    #expect(last.first == 2)
    let deleted = StickerPages(stickers: 12, page: last.first, spread: false)
    #expect(deleted.first == 1)
    #expect(deleted.next == nil)
    let reflow = StickerPages(stickers: 13, page: deleted.first, spread: true)
    #expect(reflow.first == 0)
    #expect(reflow.next == 2)
  }

  @Test func pouchMotionUsesBothScreenAxesAndKeepsThePileInside() {
    let tilt = StickerTilt(x: 0.6, y: -0.8, z: 0)
    #expect(tilt.gravity(in: .portrait) == CGPoint(x: 0.6, y: 0.8))
    #expect(tilt.gravity(in: .landscapeLeft) == CGPoint(x: -0.8, y: 0.6))
    #expect(tilt.gravity(in: .landscapeRight) == CGPoint(x: 0.8, y: -0.6))
    #expect(tilt.gravity(in: .portraitUpsideDown) == CGPoint(x: -0.6, y: -0.8))
    let down = StickerPile(gravity: tilt.gravity(in: .portrait))
    let up = StickerPile(gravity: tilt.gravity(in: .portraitUpsideDown))
    let light = tilt.pouchLight(in: .portrait)
    #expect(light.x > tilt.pouchLight(in: .portraitUpsideDown).x)
    #expect(light == StickerTilt(x: 0.8, y: 0.6, z: 0).pouchLight(in: .landscapeLeft))
    #expect(StickerTilt(x: 0, y: -0.8, z: 0.6).pouchLight(in: .portrait).y > 0)
    #expect(StickerTilt(x: 0, y: -0.8, z: -0.6).pouchLight(in: .portrait).y < 0)
    for index in 0..<6 {
      let a = down.center(index: index, count: 6)
      let b = up.center(index: index, count: 6)
      #expect(a.x > b.x)
      #expect(a.y > b.y)
      #expect(b.x >= 0.24 && a.x <= 0.76)
      #expect(b.y >= 0.34 && a.y <= 0.78)
    }
  }

  @Test func dropRequiresAnActiveLiftInsideTheRotatedSeam() throws {
    let mouth = StickerMouth(frame: CGRect(x: 64, y: 95, width: 280, height: 330))
    let point = mouth.center()
    let air = CGPoint(x: point.x, y: mouth.frame.minY - 20)
    let side = CGPoint(x: mouth.frame.maxX + 4, y: point.y)
    #expect(mouth.approaches(air))
    #expect(!mouth.contains(air))
    #expect(!mouth.contains(side))
    #expect(!mouth.contains(CGPoint(x: point.x, y: mouth.frame.midY)))
    #expect(!StickerMouth(frame: .zero).contains(.zero))
    #expect(mouth.contains(mouth.center(at: 0.76)))
    #expect(mouth.contains(mouth.center(at: 0.24)))
    #expect(mouth.center(at: 0.24).y > mouth.center(at: 0.76).y)
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let image = try renderer().image(for: .original)
    let preview = StickerAnimationPreview()
    var insertion = StickerInsertion()
    func release(_ location: CGPoint?) {
      insertion.save(preview, trigger: .release(location, mouth), image: image, store: { store }, preferences: preferences)
    }
    for miss in [air, side, nil] {
      insertion.lift(preview)
      insertion.hover(true, reduceMotion: true)
      release(miss)
      #expect(insertion.phase == .editing)
      #expect(!insertion.failed)
      #expect(insertion.addition == nil)
    }
    let rearPoint = CGPoint(x: mouth.frame.midX, y: mouth.frame.midY - mouth.frame.height / 2 - 8)
      .applying(CGAffineTransform(translationX: mouth.frame.midX, y: mouth.frame.midY)
        .rotated(by: -2 * .pi / 180).translatedBy(x: -mouth.frame.midX, y: -mouth.frame.midY))
    #expect(mouth.contains(rearPoint))
    let early = UUID()
    insertion.lift(preview)
    insertion.hover(true, reduceMotion: false, id: early)
    release(rearPoint)
    insertion.opened(early)
    #expect(insertion.phase == .editing)
    #expect(try store.stickers().isEmpty)
    let cancelled = UUID()
    insertion.lift(preview)
    insertion.hover(true, reduceMotion: false, id: cancelled)
    insertion.cancel()
    insertion.opened(cancelled)
    release(point)
    #expect(try store.stickers().isEmpty)
    let settled = UUID()
    insertion.lift(preview)
    insertion.hover(true, reduceMotion: false, id: settled)
    insertion.opened(cancelled)
    #expect(insertion.aperture == .opening(settled))
    insertion.opened(settled)
    release(rearPoint)
    release(point)
    insertion.save(preview, image: image, store: { store }, preferences: preferences)
    #expect(try store.stickers().count == 1)
    let id = try #require(insertion.addition?.id)
    #expect(insertion.phase == .inserting)
    #expect(insertion.finish()?.id == id)
    #expect(insertion.phase == .editing)
    #expect(insertion.finish() == nil)
    insertion.lift(preview)
    insertion.hover(true, reduceMotion: true)
    release(rearPoint)
    release(rearPoint)
    let saved = try store.stickers()
    #expect(saved.count == 2)
    for sticker in saved {
      #expect(try Data(contentsOf: store.url(for: sticker)) == image.pngData())
    }
  }

  @Test func compactMouthBoundsFollowTheExpandedFilm() {
    let resting = CGRect(x: 140, y: 64, width: 40, height: 47)
    let frame = StickerMouth.dropFrame(resting)
    let mouth = StickerMouth(frame: frame)
    #expect(frame.minY == resting.minY)
    #expect(frame.midX == resting.midX)
    #expect(frame.width > 90)
    #expect(mouth.front - mouth.rear >= 44)
    let point = mouth.center()
    #expect(mouth.contains(CGPoint(x: point.x, y: point.y - 21)))
    #expect(mouth.contains(CGPoint(x: point.x, y: point.y + 21)))
    #expect(!mouth.contains(CGPoint(x: point.x, y: point.y - 23)))
    #expect(!mouth.contains(CGPoint(x: point.x, y: point.y + 23)))
  }

  @Test func navigationWaitsForACurlAndFollowsTheSharedStickerAcrossRotation() {
    let current = StickerPages(stickers: 13, page: 1, spread: false)
    #expect(current.target(forward: false, turning: true) == nil)
    #expect(current.target(forward: true, turning: true) == nil)
    #expect(current.target(forward: false, turning: false) == 0)
    let completed = StickerPages(stickers: 13, page: 2, spread: false)
    #expect(completed.target(forward: false, turning: false) == 1)
    let spread = StickerPages(stickers: 13, page: 0, spread: true, sharing: 6)
    #expect(spread.first == 0)
    let single = StickerPages(stickers: 13, page: spread.first, spread: false, sharing: 6)
    #expect(single.first == 1)
    let book = CGRect(x: 18, y: 65, width: 600, height: 900)
    let anchor = StickerPageLayout.anchor(index: 6, pages: single, book: book)
    #expect(anchor.midX == 180)
    #expect(anchor.midY == 227)
    #expect(single.target(forward: true, turning: false) == 2)
  }

  @Test func posterReuseIsBoundedAndSpecificToTheBookRevision() throws {
    let frame = try #require(renderer().image(for: .original).cgImage)
    let poster = try #require(StickerPoster(finish: .original, frameCount: 1) { _ in frame })
    let cache = StickerBookPosters()
    let urls = (0...36).map { URL(filePath: "/stickers/\($0).png") }
    for url in urls.prefix(36) { cache.store(poster, for: url) }
    #expect(cache.poster(for: urls[0])?.image === poster.image)
    cache.store(poster, for: urls[36])
    #expect(cache.poster(for: urls[1]) == nil)
    #expect(cache.poster(for: urls[0])?.image === poster.image)
    #expect(StickerBookPosters().poster(for: urls[0]) == nil)
  }

  @Test func compactTipOnlyCountsVisibleVisits() {
    var tip = StickerTip()
    #expect(!tip.fits(available: 250, visits: 2))
    #expect(tip.present(visible: false, visits: 2) == 2)
    #expect(tip.fits(available: 350, visits: 2))
    #expect(tip.present(visible: true, visits: 2) == 3)
    #expect(tip.fits(available: 700, visits: 3))
    #expect(tip.present(visible: true, visits: 3) == 3)
    #expect(!StickerTip().fits(available: 700, visits: 3))
  }

  @Test func curlFacesAndAnchorsFollowTheCurrentSpread() {
    let phone = StickerPages(stickers: 19, page: 3, spread: false)
    #expect(phone.firstFace == 6)
    #expect(phone.contentIndex(face: 6) == 3)
    #expect(phone.contentIndex(face: 5) == nil)
    #expect(phone.contentIndex(face: 7) == nil)
    let wide = StickerPages(stickers: 19, page: 3, spread: true)
    #expect(wide.firstFace == 2)
    #expect(wide.contentIndex(face: 2) == 2)
    #expect(wide.contentIndex(face: 3) == 3)
    let spread = CGRect(x: 22, y: 84, width: 900, height: 620)
    let right = StickerPageLayout.anchor(index: 18, pages: wide, book: spread)
    #expect(abs(right.midX - (spread.midX + 450 * 0.27)) < 0.001)
    #expect(abs(right.midY - (spread.minY + spread.height * 0.18)) < 0.001)
    let single = CGRect(x: 24, y: 70, width: 400, height: 660)
    let rotated = StickerPageLayout.anchor(index: 18, pages: phone, book: single)
    #expect(abs(rotated.midX - (single.minX + single.width * 0.27)) < 0.001)
    #expect(abs(rotated.midY - (single.minY + single.height * 0.18)) < 0.001)
  }

  @Test func insertionKeepsLiftIntentAcrossFailurePreflightAndRepeatedRelease() async throws {
    let source = try animationSource(lines)
    let images = try await StickerPreviews.render(source)
    let image = try #require(images.images[.comic])
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    var preview = StickerAnimationPreview(finish: .comic, enabled: true)
    var insertion = StickerInsertion()
    insertion.lift(preview)
    insertion.cancel()
    #expect(insertion.phase == .editing)
    #expect(insertion.selection == nil)
    insertion.lift(preview)
    insertion.hover(true, reduceMotion: true)
    let result = await preview.check(images.animationDrawing)
    preview.complete(result, for: preview.id)
    let animated = try #require(preview.selected)
    let mouth = StickerMouth(frame: CGRect(x: 20, y: 40, width: 240, height: 260))
    let release = StickerInsertion.Trigger.release(mouth.center(), mouth)
    #expect(insertion.controls(preview).eligibility == nil)
    insertion.save(preview, trigger: release, image: image,
                   store: { try StickerCollection(container: nil) }, preferences: preferences)
    #expect(insertion.controls(preview).ready)
    #expect(insertion.selection?.ready == false)
    var rejected = StickerAnimationPreview(finish: .comic, enabled: true)
    var limited = StickerInsertion()
    limited.lift(rejected)
    limited.hover(true, reduceMotion: true)
    limited.save(rejected, trigger: release, image: image,
                 store: { try StickerCollection(container: nil) }, preferences: preferences)
    rejected.complete(.failure(.tooComplex), for: rejected.id)
    #expect(throws: StickerAnimation.Failure.tooComplex) { try limited.controls(rejected).eligibility?.get() }
    #expect(limited.selection?.ready == false)
    #expect(insertion.failed)
    #expect(insertion.addition == nil)
    #expect(try store.stickers().isEmpty)
    for _ in 0..<3 {
      insertion.save(preview, image: image, strokeCount: images.strokeCount, store: { store }, preferences: preferences)
    }
    #expect(try store.stickers().count == 1)
    let saved = try #require(insertion.addition)
    #expect(saved.finish == .comic)
    #expect(saved.strokeCount(in: preferences) == lines.count)
    #expect(try Data(contentsOf: store.url(for: saved)) == image.pngData())
    insertion.cancel()
    #expect(insertion.phase == .flying)
    var quick = StickerInsertion()
    quick.save(preview, image: image, strokeCount: images.strokeCount, store: { store }, preferences: preferences)
    let second = try #require(quick.addition)
    #expect(second.strokeCount(in: preferences) == lines.count)
    #expect(try Data(contentsOf: store.url(for: second)) == animated.png)
    #expect(try store.stickers().count == 2)
  }
}
