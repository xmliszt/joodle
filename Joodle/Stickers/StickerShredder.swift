import SwiftUI

struct StickerCut {
  static let width: CGFloat = 219
  static let pitch = width / 25
  static let travel: CGFloat = 80
  static let speed: CGFloat = 208

  struct Strip {
    let lane: Int
    let rect: CGRect
    let contents: CGRect
  }

  let aligned: CGRect
  let height: CGFloat
  let strips: [Strip]

  init?(image: CGImage, side: CGFloat, center: CGFloat, inlet: CGPoint) {
    let size = image.width
    guard size == image.height, size > 0, side > 0,
      let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
      let alpha = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let scale = side / CGFloat(size)
    var ink = CGRect.null
    var columns = [Bool](repeating: false, count: size)
    for row in 0..<size {
      for column in 0..<size where alpha[row * size + column] > 0 {
        columns[column] = true
        ink = ink.union(CGRect(x: column, y: row, width: 1, height: 1))
      }
    }
    guard !ink.isNull else { return nil }
    ink = ink.applying(CGAffineTransform(scaleX: scale, y: scale))
    let left = inlet.x - Self.width / 2
    let x = min(max(center - side / 2, left - ink.minX), left + Self.width - ink.maxX)
    aligned = CGRect(x: x, y: inlet.y - ink.maxY, width: side, height: side)
    height = ink.height
    strips = (0..<25).compactMap { lane in
      let start = left + CGFloat(lane) * Self.pitch
      let low = max(start + 0.65, x + ink.minX)
      let high = min(start + Self.pitch - 0.65, x + ink.maxX)
      guard high > low else { return nil }
      let first = max(0, Int((low - x) / scale))
      let end = min(size, Int(ceil((high - x) / scale)))
      guard columns[first..<end].contains(true) else { return nil }
      let rect = CGRect(x: low, y: -ink.height, width: high - low, height: ink.height)
      let contents = CGRect(x: (low - x) / side, y: ink.minY / side,
        width: rect.width / side, height: rect.height / side)
      return Strip(lane: lane, rect: rect, contents: contents)
    }
  }

  func offset(lane: Int, elapsed: TimeInterval) -> CGAffineTransform {
    let travel = elapsed * Self.speed - Self.travel
    let falling = max(0, (travel - height) / Self.speed)
    let drift = CGFloat(lane * 73 % 13 - 6) * falling
    return CGAffineTransform(translationX: drift * 2.5, y: travel + 550 * falling * falling + drift * 1.7)
      .rotated(by: drift * 0.1)
  }
}

struct StickerShredderOverlay: UIViewRepresentable {
  let view: StickerShredder
  let enabled: Bool
  let remove: (SavedSticker) -> Bool

  func makeUIView(context: Context) -> StickerShredder { view }

  func updateUIView(_ view: StickerShredder, context: Context) {
    view.remove = enabled ? remove : nil
    view.reduceMotion = context.environment.accessibilityReduceMotion
  }

  static func dismantleUIView(_ view: StickerShredder, coordinator: ()) {
    view.reset()
    view.remove = nil
  }
}

final class StickerShredder: UIView {
  typealias Tile = StickerBookPreview.Tile
  @MainActor private final class Lift {
    let tile: Tile
    let sticker: SavedSticker
    let start: CGPoint
    let origin: CGPoint
    let angle: CGFloat
    let art: UIImageView
    let peel: StickerPeel?
    let machine = UIImageView(image: UIImage(named: "StickerShredder"))
    let input = UIView()
    let output = UIView()
    let highlight = UIView()
    var hovering = false
    var released = false

    init(tile: Tile, sticker: SavedSticker, image: UIImage, point: CGPoint, stage: StickerShredder) {
      self.tile = tile
      self.sticker = sticker
      start = point
      let bounds = tile.art.bounds
      origin = tile.art.convert(CGPoint(x: bounds.midX, y: bounds.midY), to: stage)
      let corner = tile.art.convert(CGPoint.zero, to: stage)
      let right = tile.art.convert(CGPoint(x: bounds.width, y: 0), to: stage)
      angle = atan2(right.y - corner.y, right.x - corner.x)
      art = UIImageView(image: image)
      art.bounds = bounds
      art.center = origin
      art.transform = CGAffineTransform(rotationAngle: angle)
      art.layer.shadowOpacity = tile.art.layer.shadowOpacity
      art.layer.shadowRadius = tile.art.layer.shadowRadius
      art.layer.shadowOffset = tile.art.layer.shadowOffset
      peel = stage.reduceMotion ? nil : StickerPeel(image: image, id: sticker.id, bounds: bounds)
      peel?.attach(to: art)
    }
  }

  var remove: ((SavedSticker) -> Bool)?
  var reduceMotion = false
  private let tiles = NSHashTable<Tile>.weakObjects()
  private var current: Lift?
  private var link: CADisplayLink?
  private var feed: (cut: StickerCut, start: CFTimeInterval)?
  private var reflow: [UUID: UIImageView] = [:]
  var busy: Bool { current != nil || !reflow.isEmpty }
  var inlet: CGPoint {
    CGPoint(x: bounds.midX, y: bounds.maxY - min(bounds.height * 0.32, bounds.width > 700 ? 231 : 191))
  }

  override var bounds: CGRect {
    didSet { if bounds.size != oldValue.size { reset() } }
  }

  func register(_ tile: Tile) {
    tiles.add(tile)
    tile.art.isHidden = tile.lifted || tile.sticker.map { reflow[$0.id] != nil } == true
  }

  func detach(_ tile: Tile) {
    if current?.tile === tile, current?.released == false { reset() }
  }

  func lift(_ tile: Tile, at point: CGPoint) {
    guard !busy, remove != nil, !bounds.isEmpty, window != nil, tile.window === window,
      let sticker = tile.sticker, let image = tile.frozenImage, !tile.art.bounds.isEmpty else { return }
    let lift = Lift(tile: tile, sticker: sticker, image: image, point: point, stage: self)
    current = lift
    tile.lifted = true
    tile.art.isHidden = true
    let machine = lift.machine
    machine.bounds.size = CGSize(width: 260, height: 102)
    machine.center = CGPoint(x: inlet.x, y: inlet.y + 40)
    machine.layer.shadowOpacity = 0.29
    machine.layer.shadowRadius = 10
    machine.layer.shadowOffset = CGSize(width: 0, height: 7)
    machine.transform = hiddenTransform
    machine.alpha = 0
    lift.highlight.frame = CGRect(x: 24, y: 12, width: 212, height: 1.2)
    lift.highlight.backgroundColor = UIColor(red: 1, green: 0.78, blue: 0.47, alpha: 0.8)
    lift.highlight.alpha = 0
    machine.addSubview(lift.highlight)
    addSubview(machine)
    lift.input.frame = CGRect(x: 0, y: 0, width: bounds.width, height: inlet.y)
    addSubview(lift.input)
    lift.input.addSubview(lift.art)
    UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseOut) {
      machine.alpha = 1
      machine.transform = .identity
      lift.peel?.setLifted(true)
      if !self.reduceMotion {
        let scale = min(1.11, StickerCut.width / lift.art.bounds.width)
        lift.art.transform = CGAffineTransform(rotationAngle: lift.angle * 0.22).scaledBy(x: scale, y: scale)
        lift.art.layer.shadowRadius = 9
        lift.art.layer.shadowOffset = CGSize(width: 0, height: 10)
      }
    }
  }

  private var hiddenTransform: CGAffineTransform {
    reduceMotion ? .identity : CGAffineTransform(translationX: 0, y: bounds.height - inlet.y + 40)
  }

  func move(_ tile: Tile, to point: CGPoint) {
    guard let lift = current, lift.tile === tile, !lift.released else { return }
    let dx = point.x - lift.start.x
    let dy = point.y - lift.start.y
    lift.art.center = CGPoint(x: lift.origin.x + dx, y: lift.origin.y + dy)
    let over = abs(point.x - inlet.x) <= StickerCut.width / 2 + 10
      && (-44...35).contains(point.y - inlet.y) && hypot(dx, dy) > 12
    guard lift.hovering != over else { return }
    lift.hovering = over
    UIView.animate(withDuration: 0.13, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
      lift.highlight.alpha = over ? 1 : 0
      if !self.reduceMotion {
        lift.machine.transform = over ? CGAffineTransform(scaleX: 1.065, y: 1.065) : .identity
      }
    }
  }

  func release(_ tile: Tile, at point: CGPoint) {
    guard let lift = current, lift.tile === tile, !lift.released else { return }
    move(tile, to: point)
    lift.released = true
    let side = lift.art.bounds.width * hypot(lift.art.transform.a, lift.art.transform.b)
    guard lift.hovering, tile.sticker?.filename == lift.sticker.filename,
      let image = lift.art.image?.cgImage,
      let cut = StickerCut(image: image, side: side, center: lift.art.center.x, inlet: inlet),
      remove?(lift.sticker) == true else {
      settle(lift, returning: true)
      return
    }
    if reduceMotion {
      settle(lift, returning: false)
      return
    }
    UIView.animate(withDuration: 0.17, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
      lift.machine.transform = .identity
      lift.highlight.alpha = 0.3
      lift.peel?.setLifted(false)
      lift.art.layer.shadowOpacity = 0
      lift.art.center = CGPoint(x: cut.aligned.midX, y: cut.aligned.midY)
      let scale = side / lift.art.bounds.width
      lift.art.transform = CGAffineTransform(scaleX: scale, y: scale)
    } completion: { [weak self] _ in
      guard let self, current === lift else { return }
      lift.peel?.remove()
      lift.input.clipsToBounds = true
      let outlet = inlet.y + StickerCut.travel
      lift.output.frame = CGRect(x: 0, y: outlet, width: bounds.width, height: bounds.height - outlet)
      lift.output.clipsToBounds = true
      addSubview(lift.output)
      for strip in cut.strips {
        let slice = UIView(frame: strip.rect)
        slice.layer.contents = image
        slice.layer.contentsRect = strip.contents
        lift.output.addSubview(slice)
      }
      feed = (cut, CACurrentMediaTime())
      link = CADisplayLink(target: self, selector: #selector(advance))
      link?.add(to: .main, forMode: .common)
    }
  }

  @objc private func advance() {
    guard let lift = current, let feed else { return }
    let elapsed = CACurrentMediaTime() - feed.start
    lift.art.center.y = feed.cut.aligned.midY + elapsed * StickerCut.speed
    for (view, strip) in zip(lift.output.subviews, feed.cut.strips) {
      view.transform = feed.cut.offset(lane: strip.lane, elapsed: elapsed)
    }
    if lift.output.subviews.allSatisfy({ $0.frame.minY > lift.output.bounds.height }) {
      link?.invalidate()
      settle(lift, returning: false)
    }
  }

  private func settle(_ lift: Lift, returning: Bool) {
    UIView.animate(withDuration: reduceMotion ? 0.12 : 0.275, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
      lift.highlight.alpha = 0
      lift.machine.transform = .identity
      if returning && !self.reduceMotion {
        lift.art.center = lift.origin
        lift.art.transform = CGAffineTransform(rotationAngle: lift.angle)
        lift.art.layer.shadowOffset = lift.tile.art.layer.shadowOffset
        lift.art.layer.shadowRadius = lift.tile.art.layer.shadowRadius
        lift.peel?.setLifted(false)
      } else {
        lift.art.alpha = 0
      }
    } completion: { [weak self] _ in
      guard let self, current === lift else { return }
      UIView.animate(withDuration: 0.16, delay: 0, options: .curveEaseIn) {
        lift.machine.transform = self.hiddenTransform
        lift.machine.alpha = 0
      } completion: { [weak self] _ in
        if self?.current === lift { self?.finish() }
      }
    }
  }

  private func finish() {
    link?.invalidate()
    link = nil
    feed = nil
    guard let lift = current else { return }
    current = nil
    lift.tile.lifted = false
    lift.tile.art.isHidden = false
    lift.machine.removeFromSuperview()
    lift.input.removeFromSuperview()
    lift.output.removeFromSuperview()
  }

  func reset() {
    finish()
    endReflow()
  }

  func reflow(from old: [SavedSticker], to new: [SavedSticker], pages: StickerPages) {
    guard !reduceMotion, old.count == new.count + 1, reflow.isEmpty else { return }
    let missing = zip(old, new).prefix { $0.id == $1.id }.count
    guard old.dropFirst(missing + 1).elementsEqual(new.dropFirst(missing), by: { $0.id == $1.id }) else { return }
    let start = pages.first * StickerPages.capacity
    let end = min(old.count, start + pages.stride * StickerPages.capacity)
    guard start <= missing, missing < end else { return }
    let visible = tiles.allObjects.filter { $0.window === window && bounds.contains(center($0)) }
    func tile(_ index: Int) -> Tile? {
      visible.first { $0.sticker?.id == old[index].id }
    }
    func center(_ tile: Tile) -> CGPoint {
      tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: self)
    }
    func rotation(_ tile: Tile) -> CGAffineTransform {
      let left = tile.convert(CGPoint.zero, to: self)
      let right = tile.convert(CGPoint(x: tile.bounds.width, y: 0), to: self)
      return CGAffineTransform(rotationAngle: atan2(right.y - left.y, right.x - left.x))
    }
    let shifts = ((missing + 1)..<end).compactMap { index -> (UIImageView, Tile)? in
      guard let source = tile(index), let target = tile(index - 1), let image = source.frozenImage else { return nil }
      let art = UIImageView(image: image)
      art.bounds = source.art.bounds
      art.center = center(source)
      art.transform = rotation(source)
      art.layer.shadowOpacity = source.art.layer.shadowOpacity
      art.layer.shadowRadius = source.art.layer.shadowRadius
      art.layer.shadowOffset = source.art.layer.shadowOffset
      reflow[old[index].id] = art
      source.art.isHidden = true
      insertSubview(art, at: 0)
      return (art, target)
    }
    guard let first = shifts.first?.0 else { return }
    UIView.animate(withDuration: 0.33, delay: 0, options: .curveEaseOut) {
      for (art, target) in shifts {
        art.center = center(target)
        art.transform = rotation(target)
      }
    } completion: { [weak self] _ in
      if self?.reflow.values.contains(first) == true { self?.endReflow() }
    }
  }

  private func endReflow() {
    reflow.values.forEach { $0.removeFromSuperview() }
    reflow.removeAll()
    for tile in tiles.allObjects { tile.art.isHidden = tile.lifted }
  }
}
