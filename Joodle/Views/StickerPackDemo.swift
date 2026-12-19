import SwiftUI

@MainActor
final class StickerPackSamples {
  static let still = StickerPackSamples(settled: true)
  private static let proCount = 20
  private static let catalog = pieces(from: UIImage(named: "StickerPackSamples")?.cgImage)

  static func pieces(from image: CGImage?) -> [StickerPiece] {
    let finishes: [StickerFinish] = [.outline, .outline, .shiny, .puffy, .comic]
    guard let image, image.width.isMultiple(of: finishes.count) else { return [] }
    let side = image.width / finishes.count
    guard image.height == side * (proCount / finishes.count) else { return [] }
    var pieces: [StickerPiece] = []
    for index in 0..<proCount {
      let finish = finishes[index % finishes.count]
      let rect = CGRect(x: index % finishes.count * side, y: index / finishes.count * side,
                        width: side, height: side)
      guard let poster = StickerPoster(finish: finish, frameCount: 1, frameAt: { _ in image.cropping(to: rect) })
      else { return [] }
      pieces.append(StickerPiece(sticker: SavedSticker(finish: finish, number: index + 1), modified: nil,
                                 poster: poster, footprint: StickerFootprint()))
    }
    return pieces
  }

  private let settled: Bool
  private let suppliedPieces: [StickerPiece]?
  private(set) lazy var free = pouch(count: StickerPages.capacity)
  private(set) lazy var pro = pouch(count: Self.proCount)
  private(set) lazy var isComplete = free.simulation.bodies.count == StickerPages.capacity &&
    pro.simulation.bodies.count == Self.proCount
  private static let fallDuration = 0.72
  private static let handoffDuration = 0.25
  private var fallTime: TimeInterval

  init(settled: Bool = false, pieces: [StickerPiece]? = nil) {
    self.settled = settled
    suppliedPieces = pieces
    fallTime = settled ? Self.fallDuration + Self.handoffDuration : 0
  }

  private func pouch(count: Int) -> StickerContents {
    let contents = StickerContents()
    let catalog = suppliedPieces ?? Self.catalog
    guard catalog.count == Self.proCount else { return contents }
    contents.replace(Array(catalog.prefix(count)))
    contents.simulation.arrangeSamples(settled: settled)
    if settled { contents.simulation.supportSamples() }
    return contents
  }

  func advance(gravity: CGPoint, elapsed: TimeInterval) {
    guard isComplete else { return }
    let previous = fallTime
    fallTime += min(elapsed, 1 / 24)
    let blend = min(1, max(0, (fallTime - Self.fallDuration) / Self.handoffDuration))
    let force = CGPoint(x: gravity.x * blend, y: 1 + (gravity.y - 1) * blend)
    for pouch in [free, pro] {
      if previous < Self.fallDuration && fallTime >= Self.fallDuration {
        pouch.simulation.supportSamples()
      }
      _ = pouch.simulation.advance(gravity: force, elapsed: elapsed)
    }
  }
}

struct StickerPackDemo: View {
  let samples: StickerPackSamples
  let active: Bool
  @State private var light = CGPoint.zero
  @State private var gravity = CGPoint(x: 0, y: 1)

  var moving: Bool { active && samples.isComplete }

  private var simulating: Bool {
    moving && (!samples.free.simulation.isResting(gravity: gravity) ||
               !samples.pro.simulation.isResting(gravity: gravity))
  }

  var body: some View {
    HStack(spacing: 18) {
      plan(pro: false)
      plan(pro: true)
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

  private func plan(pro: Bool) -> some View {
    let value = pro ? Text("Unlimited") : Text(StickerPages.capacity, format: .number)
    return VStack(spacing: 12) {
      DemoBadge(isPro: pro)
      if samples.isComplete {
        StickerPouch(open: false, moving: false, interactive: false, contents: pro ? samples.pro : samples.free)
          .overlay { PouchLip(separation: 0, front: true, light: moving ? light : .zero) }
          .aspectRatio(StickerFootprint.pouchAspect, contentMode: .fit)
          .rotationEffect(.degrees(pro ? -StickerMouth.tilt : StickerMouth.tilt))
      } else {
        value
          .font(.appFont(size: 22, weight: .bold))
          .foregroundColor(.appTextPrimary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(pro ? Text("Pro") : Text("Free"))
    .accessibilityValue(value)
  }
}
