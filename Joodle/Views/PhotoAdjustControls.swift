//
//  PhotoAdjustControls.swift
//  Joodle
//
//  The ring that rotates the tracing-reference photo.
//
//  • `PhotoRotationDial` — a rotary band that wraps the canvas like the rotation
//    ring on an old polaroid camera. Short accent creases run around the band
//    and scroll as the dial turns — dim at rest, and lighting up under an accent
//    halo that follows the finger. Grab the ring and turn it — the finger's
//    angle around the center drives the photo's rotation (finger clockwise →
//    photo clockwise), unbounded across full turns; each crease crossing fires
//    the shared haptic + click, and double-tapping resets the photo.
//
//  It is purely presentational — it renders the current value and reports new
//  ones through callbacks.
//

import SwiftUI

// MARK: - Touch glow

/// Eased 0→1 touch strength shared by the photo-adjust controls: it rises while a finger is
/// down, falls back to 0 after release, and always resumes from wherever the
/// previous fade left off, so a release mid-bloom reverses without a jump.
/// `animating` goes false once a fade has settled, letting the host pause its
/// display-linked timeline until the next touch.
struct TouchGlow {
  /// Rise / fall duration.
  let fadeDuration: TimeInterval

  private(set) var isOn = false
  private(set) var animating = false
  /// Bumped on every state change, so a settle scheduled by an earlier change
  /// can't unmount a fade that has since superseded it.
  private(set) var generation = 0
  private var changedAt = Date.distantPast
  private var strengthAtChange: CGFloat = 0

  init(fadeDuration: TimeInterval = 0.15) {
    self.fadeDuration = fadeDuration
  }

  /// Strength at `date` while fading, or the settled value once the fade has
  /// finished — so a stale timeline date can never matter at rest.
  func strength(at date: Date) -> CGFloat {
    guard animating else { return isOn ? 1 : 0 }
    let target: CGFloat = isOn ? 1 : 0
    let progress = min(max(date.timeIntervalSince(changedAt) / fadeDuration, 0), 1)
    let eased = CGFloat(progress * progress * (3 - 2 * progress))
    return strengthAtChange + (target - strengthAtChange) * eased
  }

  /// Flips the target state and re-anchors the fade at the current strength.
  /// Returns false when already in that state (nothing to do).
  mutating func setOn(_ on: Bool, now: Date = Date()) -> Bool {
    guard on != isOn else { return false }
    strengthAtChange = strength(at: now)
    changedAt = now
    isOn = on
    animating = true
    generation += 1
    return true
  }

  /// Ends the fade — call once `fadeDuration` has elapsed.
  mutating func settle() {
    animating = false
  }
}

// MARK: - Rotation dial

/// A hollow rotary band of `bandWidth` around a rounded rect of `innerSize`.
/// Short accent creases follow the band and scroll as the dial turns — dim at
/// rest, lengthening and brightening toward the finger under a radial accent
/// halo — and an accent indicator dot at the top center rides the rotating
/// surface to show how far the dial has turned. Turning is angular: the
/// finger's angle around the center drives the rotation, unbounded across full
/// turns. Each crease crossing fires the shared haptic + click; double-tapping
/// the band calls `onReset`. Only the band is drawn and hit-tested, so whatever
/// it wraps stays visible and interactive.
struct PhotoRotationDial: View {
  /// Current photo rotation (unbounded — the dial can be spun any number of turns).
  var rotation: Angle
  var onRotationChange: (Angle) -> Void
  var onReset: () -> Void = {}
  /// Size of the rect the band wraps.
  var innerSize: CGSize
  /// Corner radius of the rect the band wraps, so the band stays concentric with it.
  var innerCornerRadius: CGFloat
  var bandWidth: CGFloat = PhotoRotationDial.defaultBandWidth
  var photoStrip: PhotoStrip?

  nonisolated static let defaultBandWidth: CGFloat = 24
  /// Target spacing between creases along the band's mid contour (points).
  private let creaseSpacing: CGFloat = 13
  /// Half-length of a crease across the band, as a fraction of the band width.
  private let creaseReachFraction: CGFloat = 0.16
  /// Radius of the indicator dot as a fraction of the band width.
  private let indicatorRadiusFraction: CGFloat = 0.19
  /// Reach of the soft accent halo that blooms under the finger while turning.
  private let glowRadius: CGFloat = 46
  /// Gaussian falloff (points) of the per-crease brighten/lengthen influence.
  private let influenceSigma: CGFloat = 34

  /// Glow strength under the finger — blooms in while the dial is being turned
  /// and fades out on release.
  @State private var touchGlow = TouchGlow()
  /// Latest finger position in the dial's own space, clamped to its bounds, so
  /// the halo stays on the band when a turn drags past the dial's edge.
  @State private var touchPoint: CGPoint = .zero
  /// Finger angle (radians, atan2 in the view's y-down space) at the previous
  /// drag frame, so per-frame angular deltas accumulate into unbounded rotation.
  @State private var lastAngle: CGFloat?
  @GestureState private var trackingTurn = false
  /// Rotation (deg) captured at drag start; the accumulated finger sweep adds to it.
  @State private var anchorDegrees: Double = 0
  /// Signed finger sweep (deg) since drag start.
  @State private var sweptDegrees: Double = 0
  /// Last crease index crossed, so a tick fires once per crossing.
  @State private var lastTickIndex: Int = .min
  /// End time of the last tap-like touch, for the manual double-tap detection:
  /// a simultaneous `TapGesture` races the zero-distance drag's trailing events
  /// and can lose the reset.
  @State private var lastTapEndedAt: Date?

  private var outerSize: CGSize {
    CGSize(width: innerSize.width + Self.defaultBandWidth * 2, height: innerSize.height + Self.defaultBandWidth * 2)
  }
  private var midSize: CGSize {
    CGSize(width: innerSize.width + bandWidth, height: innerSize.height + bandWidth)
  }
  private var band: RotationBand {
    RotationBand(bandWidth: bandWidth, innerCornerRadius: innerCornerRadius)
  }

  private static var darkAccent: Color {
    Color(UIColor(.appAccent).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
  }

  /// Number of creases around the band. Chosen so they tile the closed loop
  /// evenly and scroll exactly once per full turn — which also fixes the haptic
  /// cadence at `360 / creaseCount` degrees per crease.
  private var creaseCount: Int {
    let perimeter = RoundedRectOutline(
      size: midSize, cornerRadius: innerCornerRadius + bandWidth / 2, center: .zero
    ).perimeter
    return max(4, Int((perimeter / creaseSpacing).rounded()))
  }

  var body: some View {
    // One stable TimelineView whose schedule pauses at rest: swapping the
    // hierarchy on touch-down would cancel the in-flight turn gesture and the
    // glow would stick on.
    TimelineView(.animation(minimumInterval: nil, paused: !touchGlow.animating)) { timeline in
      Canvas(opaque: false) { context, size in
        drawDial(context, size: size, glow: touchGlow.strength(at: timeline.date))
      }
    }
    .frame(width: outerSize.width, height: outerSize.height)
    .background {
      if photoStrip?.active != true { band.fill(Color.black, style: FillStyle(eoFill: true)) }
    }
    .clipShape(band, style: FillStyle(eoFill: true))
    .overlay {
      if photoStrip?.active != true {
        RoundedRectangle(cornerRadius: innerCornerRadius + bandWidth, style: .continuous)
          .stroke(Color.white.opacity(0.2), lineWidth: 1)
      }
    }
    .contentShape(band, eoFill: true)
    .gesture(dialDrag)
    .onChange(of: trackingTurn) { _, tracking in
      if !tracking, lastAngle != nil { endTurn() }
    }
  }

  private func drawDial(_ context: GraphicsContext, size: CGSize, glow: CGFloat) {
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    let outline = RoundedRectOutline(
      size: midSize, cornerRadius: innerCornerRadius + bandWidth / 2, center: center)
    let perimeter = outline.perimeter
    let count = creaseCount
    let accent = Self.darkAccent

    // Soft accent halo under the finger, fading to clear at its edge. Drawn
    // beneath the marks so they read as lit *by* it, and trimmed by the dial's
    // own clip so the light spills along the band's rounded corners.
    if glow > 0.01 {
      let glowRect = CGRect(
        x: touchPoint.x - glowRadius, y: touchPoint.y - glowRadius,
        width: glowRadius * 2, height: glowRadius * 2
      )
      context.fill(
        Circle().path(in: glowRect),
        with: .radialGradient(
          Gradient(colors: [accent.opacity(0.45 * glow), .clear]),
          center: touchPoint,
          startRadius: 0,
          endRadius: glowRadius
        )
      )
    }

    // Creases: uniform short ticks sampled at even arc-length steps around the
    // band's mid contour, scrolling by the current rotation so the dial visibly
    // turns. Each is a segment across the band along the local outward normal.
    // They sit dim at rest and lengthen and brighten toward the finger, so the
    // ruler lights up only where it's grabbed.
    let scroll = CGFloat(rotation.degrees / 360) * perimeter
    let baseReach = bandWidth * creaseReachFraction
    context.drawLayer { layer in
      if glow > 0.01 {
        layer.addFilter(.shadow(color: accent.opacity(0.9 * glow), radius: 3))
      }
      for k in 0..<count {
        let d = CGFloat(k) / CGFloat(count) * perimeter + scroll
        let sample = outline.sample(at: d)
        let lit = influence(at: sample.point, glow: glow)
        let reach = baseReach * (1 + 0.7 * lit)
        let p0 = CGPoint(
          x: sample.point.x - sample.normal.dx * reach,
          y: sample.point.y - sample.normal.dy * reach)
        let p1 = CGPoint(
          x: sample.point.x + sample.normal.dx * reach,
          y: sample.point.y + sample.normal.dy * reach)
        var crease = Path()
        crease.move(to: p0)
        crease.addLine(to: p1)
        layer.stroke(
          crease,
          with: .color(accent.opacity(0.22 + 0.78 * lit)),
          style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
      }
    }

    // Rotation indicator — an accent-filled dot painted on the band at the top
    // center. It rides the rotating surface (same `scroll` as the creases), so
    // it travels along the band — right as the photo turns clockwise — and marks
    // how far the dial has turned. Top-center sits at arc-length `straightHalfX`
    // from the outline's start (the top edge's left end).
    let topCenterDistance = outline.straightHalfX
    let indicator = outline.sample(at: topCenterDistance + scroll)
    let dotRadius = bandWidth * indicatorRadiusFraction
    let dotRect = CGRect(
      x: indicator.point.x - dotRadius, y: indicator.point.y - dotRadius,
      width: dotRadius * 2, height: dotRadius * 2)
    context.drawLayer { layer in
      // Its bloom swells as the finger passes over it, on top of the resting
      // glow that keeps the origin readable when the dial is idle.
      let bloom = 0.5 + 0.5 * influence(at: indicator.point, glow: glow)
      layer.addFilter(.shadow(color: accent.opacity(0.9 * bloom), radius: 4 + 4 * bloom))
      layer.fill(Circle().path(in: dotRect), with: .color(accent))
    }
  }

  /// Return the Gaussian falloff of the finger's influence at `point`, scaled by `glow`.
  private func influence(at point: CGPoint, glow: CGFloat) -> CGFloat {
    guard glow > 0.01 else { return 0 }
    let d = hypot(point.x - touchPoint.x, point.y - touchPoint.y)
    return exp(-pow(d / influenceSigma, 2)) * glow
  }

  /// Flips the glow's target state and schedules the timeline to pause again
  /// once the fade completes.
  private func setTouching(_ touching: Bool) {
    guard touchGlow.setOn(touching) else { return }
    let generation = touchGlow.generation
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: UInt64((touchGlow.fadeDuration + 0.05) * 1_000_000_000))
      guard generation == touchGlow.generation else { return }
      touchGlow.settle()
    }
  }

  private func endTurn() {
    lastAngle = nil
    setTouching(false)
    photoStrip?.adjustmentChanged(false)
  }

  private var dialDrag: some Gesture {
    DragGesture(minimumDistance: 0)
      .updating($trackingTurn) { _, tracking, _ in tracking = true }
      .onChanged { value in
        let angle = atan2(value.location.y - outerSize.height / 2, value.location.x - outerSize.width / 2)
        touchPoint = CGPoint(
          x: min(max(value.location.x, 0), outerSize.width),
          y: min(max(value.location.y, 0), outerSize.height)
        )
        if lastAngle == nil {
          photoStrip?.adjustmentChanged(true)
          lastAngle = angle
          anchorDegrees = rotation.degrees
          sweptDegrees = 0
          setTouching(true)
        } else if let last = lastAngle {
          var delta = angle - last
          // Shortest-arc wrap so crossing the ±π seam doesn't jump a full turn.
          if delta > .pi { delta -= 2 * .pi }
          if delta < -.pi { delta += 2 * .pi }
          sweptDegrees += Double(delta) * 180 / .pi
          lastAngle = angle
        }
        let newDegrees = anchorDegrees + sweptDegrees

        // One click per crease crossing — creases scroll once per full turn, so
        // a crease passes the reference every 360/creaseCount degrees.
        let step = 360.0 / Double(creaseCount)
        let index = Int((newDegrees / step).rounded())
        if index != lastTickIndex {
          lastTickIndex = index
          Haptic.playTick(major: false)
        }

        onRotationChange(.degrees(newDegrees))
      }
      .onEnded { value in
        endTurn()
        // Manual double-tap detection: two barely-moved touches in quick
        // succession reset the photo.
        let isTap = hypot(value.translation.width, value.translation.height) < 10
        if isTap, let last = lastTapEndedAt, Date().timeIntervalSince(last) < 0.35 {
          lastTapEndedAt = nil
          Haptic.playTick(major: true)
          lastTickIndex = 0
          withAnimation(.easeOut(duration: 0.3)) {
            onReset()
          }
        } else {
          lastTapEndedAt = isTap ? Date() : nil
        }
      }
  }
}

/// Keep the hole fixed to the glass while the outer edge moves inside a full-width frame.
struct RotationBand: Shape {
  var bandWidth: CGFloat
  var innerCornerRadius: CGFloat

  func path(in rect: CGRect) -> Path {
    paths(in: rect).band
  }

  func paths(in rect: CGRect) -> (band: Path, outline: Path) {
    let margin = PhotoRotationDial.defaultBandWidth
    let glass = rect.insetBy(dx: margin, dy: margin)
    var path = Path()
    path.addRoundedRect(
      in: glass.insetBy(dx: -bandWidth, dy: -bandWidth),
      cornerSize: CGSize(width: innerCornerRadius + bandWidth, height: innerCornerRadius + bandWidth),
      style: .continuous)
    let outline = path
    path.addRoundedRect(
      in: glass,
      cornerSize: CGSize(width: innerCornerRadius, height: innerCornerRadius), style: .continuous)
    return (path, outline)
  }
}

// MARK: - Rounded-rect outline

/// Analytic arc-length parametrization of a centered rounded-rect outline, used
/// to place the rotation dial's creases evenly around the band and give each a
/// correct outward unit normal. Walks clockwise from the top edge's left end:
/// top edge → TR corner → right edge → BR corner → bottom edge → BL corner →
/// left edge → TL corner.
private struct RoundedRectOutline {
  let center: CGPoint
  let cornerRadius: CGFloat
  /// Half the width and height.
  let halfWidth: CGFloat
  let halfHeight: CGFloat
  /// Half-length of the horizontal and vertical straight runs.
  let straightHalfX: CGFloat
  let straightHalfY: CGFloat

  init(size: CGSize, cornerRadius: CGFloat, center: CGPoint) {
    let radius = min(cornerRadius, size.width / 2, size.height / 2)
    self.center = center
    self.cornerRadius = radius
    self.halfWidth = size.width / 2
    self.halfHeight = size.height / 2
    self.straightHalfX = size.width / 2 - radius
    self.straightHalfY = size.height / 2 - radius
  }

  private var cornerLen: CGFloat { cornerRadius * .pi / 2 }
  var perimeter: CGFloat { straightHalfX * 4 + straightHalfY * 4 + cornerLen * 4 }

  struct Sample {
    let point: CGPoint
    let normal: CGVector
  }

  /// Point + outward unit normal at arc-length `rawD`, wrapped into the outline.
  func sample(at rawD: CGFloat) -> Sample {
    let p = perimeter
    var d = rawD.truncatingRemainder(dividingBy: p)
    if d < 0 { d += p }
    let ex = straightHalfX * 2
    let ey = straightHalfY * 2
    let c = cornerLen
    let r = cornerRadius

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: center.x + x, y: center.y + y)
    }
    func corner(_ startAngle: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ d: CGFloat) -> Sample {
      let phi = startAngle + (r > 0 ? d / r : 0)
      let n = CGVector(dx: cos(phi), dy: sin(phi))
      return Sample(point: pt(cx + r * n.dx, cy + r * n.dy), normal: n)
    }

    if d < ex { return Sample(point: pt(-straightHalfX + d, -halfHeight), normal: CGVector(dx: 0, dy: -1)) }
    d -= ex
    if d < c { return corner(-.pi / 2, straightHalfX, -straightHalfY, d) }
    d -= c
    if d < ey { return Sample(point: pt(halfWidth, -straightHalfY + d), normal: CGVector(dx: 1, dy: 0)) }
    d -= ey
    if d < c { return corner(0, straightHalfX, straightHalfY, d) }
    d -= c
    if d < ex { return Sample(point: pt(straightHalfX - d, halfHeight), normal: CGVector(dx: 0, dy: 1)) }
    d -= ex
    if d < c { return corner(.pi / 2, -straightHalfX, straightHalfY, d) }
    d -= c
    if d < ey { return Sample(point: pt(-halfWidth, straightHalfY - d), normal: CGVector(dx: -1, dy: 0)) }
    d -= ey
    return corner(.pi, -straightHalfX, -straightHalfY, d)
  }
}

// MARK: - Previews

#Preview("Rotation dial") {
  struct Host: View {
    @State private var rotation: Angle = .zero
    var body: some View {
      ZStack {
        Color.black
        RoundedRectangle(cornerRadius: 30, style: .continuous)
          .fill(Color.white)
          .frame(width: 300, height: 300)
        PhotoRotationDial(
          rotation: rotation,
          onRotationChange: { rotation = $0 },
          innerSize: CGSize(width: 304, height: 304),
          innerCornerRadius: 32
        )
      }
      .ignoresSafeArea()
    }
  }
  return Host()
}
