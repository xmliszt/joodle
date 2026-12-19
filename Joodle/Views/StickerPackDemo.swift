import SwiftUI

@MainActor
final class StickerPackSamples {
  let free = StickerContents()
  let pro = StickerContents()
  var needsEntrance = true
  private var lastDrop: ContinuousClock.Instant?

  func prepare(reduceMotion: Bool) async throws {
    if pro.posters.isEmpty {
      let pieces = try await Self.render()
      try Task.checkCancellation()
      free.replace(Array(pieces.prefix(StickerPages.capacity)), reduceMotion: true)
      pro.replace(pieces, reduceMotion: true)
    }

    if reduceMotion {
      for contents in [free, pro] {
        contents.simulation = StickerSimulation()
        contents.replace(contents.posters, reduceMotion: true)
      }
      lastDrop = nil
    } else if needsEntrance && lastDrop.map({ $0.duration(to: .now) > .seconds(2) }) != false {
      free.simulation.dropSamples()
      pro.simulation.dropSamples()
      lastDrop = .now
    }
    needsEntrance = reduceMotion
  }

  @concurrent
  private static func render() async throws -> [StickerPiece] {
    let drawings = [3, 7, 84, 45, 56, 24, 15, 55, 19, 34]
    let inks: [UIColor] = [.systemIndigo, .systemGreen, .systemPink, .systemBlue, .systemPurple]
    let finishes: [StickerFinish] = [.outline, .outline, .shiny, .puffy, .comic]
    let art = try drawings.enumerated().map { index, drawing in
      try Task.checkCancellation()
      guard CAROUSEL_DOODLES.indices.contains(drawing) else { throw CocoaError(.fileReadCorruptFile) }
      let doodle = CAROUSEL_DOODLES[drawing]
      let strokes = doodle.paths.map {
        PathData(points: $0.points, isDot: $0.isDot)
      }
      let finish = finishes[index % finishes.count]
      let image = try StickerRenderer.frame(
        paths: strokes.map { ($0.makePath().cgPath, $0.isDot || $0.points.count == 1) },
        inkColor: inks[index % inks.count], drawingBounds: doodle.bounds, finish: finish)
      guard let poster = StickerPoster(finish: finish, frameCount: 1, frameAt: { _ in image.cgImage })
      else { throw CocoaError(.fileReadCorruptFile) }
      return (finish, poster, StickerFootprint(image: image.cgImage, strokeCount: strokes.count))
    }
    return (0..<20).map { index in
      let (finish, poster, footprint) = art[index % art.count]
      return StickerPiece(sticker: SavedSticker(finish: finish, number: index + 1), modified: nil,
                          poster: poster, footprint: footprint)
    }
  }
}

struct StickerPackDemo: View {
  let samples: StickerPackSamples
  let active: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var light = CGPoint.zero
  @State private var gravity = CGPoint(x: 0, y: 1)
  @State private var ready = false

  private var moving: Bool { active && ready && !reduceMotion }

  private var simulating: Bool {
    moving && (!samples.free.simulation.isResting(gravity: gravity) ||
               !samples.pro.simulation.isResting(gravity: gravity))
  }

  var body: some View {
    HStack(spacing: 18) {
      pouch(samples.free, pro: false)
      pouch(samples.pro, pro: true)
    }
    .frame(maxWidth: 342)
    .padding(.bottom, 38)
    .allowsHitTesting(false)
    .task(id: active ? reduceMotion : nil) {
      guard active else { return }
      do {
        try await samples.prepare(reduceMotion: reduceMotion)
        ready = true
      } catch {
        ready = false
      }
    }
    .overlay {
      if moving {
        PouchLight(light: $light, onGravity: { gravity = $0 })
          .allowsHitTesting(false)
          .onAppear { MotionManager.shared.startUpdates() }
          .onDisappear {
            MotionManager.shared.stopUpdates()
            light = .zero
            gravity = CGPoint(x: 0, y: 1)
          }
      }
    }
    .task(id: simulating) {
      guard simulating else { return }
      var last = CACurrentMediaTime()
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled else { return }
        let now = CACurrentMediaTime()
        _ = samples.free.simulation.advance(gravity: gravity, elapsed: now - last)
        _ = samples.pro.simulation.advance(gravity: gravity, elapsed: now - last)
        last = now
      }
    }
  }

  private func pouch(_ contents: StickerContents, pro: Bool) -> some View {
    VStack(spacing: 12) {
      DemoBadge(isPro: pro)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pro ? Text("Pro") : Text("Free"))
      StickerPouch(open: false, moving: false, interactive: false, contents: contents)
        .overlay { PouchLip(separation: 0, front: true, light: moving ? light : .zero) }
        .aspectRatio(StickerFootprint.pouchAspect, contentMode: .fit)
        .rotationEffect(.degrees(pro ? -StickerMouth.tilt : StickerMouth.tilt))
        .accessibilityHidden(true)
    }
  }
}
