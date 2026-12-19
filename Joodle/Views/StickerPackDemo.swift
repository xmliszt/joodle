import SwiftUI

@MainActor
final class StickerPackSamples {
  private static let catalog: [StickerPiece] = {
    guard let image = UIImage(named: "StickerPackSamples")?.cgImage else { return [] }
    let finishes: [StickerFinish] = [.outline, .outline, .shiny, .puffy, .comic]
    let side = image.width / finishes.count
    return (0..<20).compactMap { index in
      let finish = finishes[index % finishes.count]
      let rect = CGRect(x: index % finishes.count * side, y: index / finishes.count * side,
                        width: side, height: side)
      guard let poster = StickerPoster(finish: finish, frameCount: 1, frameAt: { _ in image.cropping(to: rect) })
      else { return nil }
      return StickerPiece(sticker: SavedSticker(finish: finish, number: index + 1), modified: nil,
                          poster: poster, footprint: StickerFootprint())
    }
  }()

  lazy var free = Self.pouch(count: StickerPages.capacity)
  lazy var pro = Self.pouch(count: 20)
  var needsEntrance = true
  private var lastDrop: ContinuousClock.Instant?
  private var fallTime: TimeInterval = 0

  private static func pouch(count: Int) -> StickerContents {
    let contents = StickerContents()
    contents.replace(Array(catalog.prefix(count)))
    contents.simulation.arrangeSamples(settled: false)
    return contents
  }

  func prepare(reduceMotion: Bool, now: ContinuousClock.Instant = .now) {
    guard reduceMotion || needsEntrance else { return }
    needsEntrance = reduceMotion
    if !reduceMotion, let lastDrop, lastDrop.duration(to: now) < .seconds(2) { return }
    for pouch in [free, pro] {
      pouch.simulation = StickerSimulation()
      pouch.replace(pouch.posters)
      pouch.simulation.arrangeSamples(settled: reduceMotion)
    }
    fallTime = 0
    lastDrop = reduceMotion ? nil : now
  }

  func advance(gravity: CGPoint, elapsed: TimeInterval) {
    let fallDuration = 0.72
    let previous = fallTime
    fallTime += min(elapsed, 1 / 24)
    let blend = min(1, max(0, (fallTime - fallDuration) / 0.25))
    let force = CGPoint(x: gravity.x * blend, y: 1 + (gravity.y - 1) * blend)
    for pouch in [free, pro] {
      if previous < fallDuration && fallTime >= fallDuration {
        pouch.simulation.supportSamples()
      }
      _ = pouch.simulation.advance(gravity: force, elapsed: elapsed)
    }
  }
}

struct StickerPackDemo: View {
  let samples: StickerPackSamples
  let active: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var light = CGPoint.zero
  @State private var gravity = CGPoint(x: 0, y: 1)

  private var moving: Bool { active && !reduceMotion }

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
        samples.advance(gravity: gravity, elapsed: now - last)
        last = now
      }
    }
  }

  private func pouch(_ contents: StickerContents, pro: Bool) -> some View {
    VStack(spacing: 12) {
      DemoBadge(isPro: pro)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pro ? Text("Pro") : Text("Free"))
        .accessibilityValue(pro ? Text("Unlimited") : Text(StickerPages.capacity, format: .number))
      StickerPouch(open: false, moving: false, interactive: false, contents: contents)
        .overlay { PouchLip(separation: 0, front: true, light: moving ? light : .zero) }
        .aspectRatio(StickerFootprint.pouchAspect, contentMode: .fit)
        .rotationEffect(.degrees(pro ? -StickerMouth.tilt : StickerMouth.tilt))
        .accessibilityHidden(true)
    }
  }
}
