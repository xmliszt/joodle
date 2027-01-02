import SwiftUI

struct PhotoCanvasControls: View, Animatable {
  let camera: CameraReferenceContext
  let isExpanded: Bool
  let inFront: Bool
  var radius: CGFloat

  var animatableData: CGFloat {
    get { radius }
    set { radius = newValue }
  }

  var body: some View {
    CameraControls(camera: camera, isExpanded: isExpanded, inFront: inFront, radius: radius)
  }
}

// A camera change can leave an Animatable view at the same radius without updating its body.
private struct CameraControls: View {
  @ObservedObject var camera: CameraReferenceContext
  let isExpanded: Bool
  let inFront: Bool
  let radius: CGFloat

  var body: some View {
    if isExpanded, camera.backdropImage != nil, camera.mode != .live, camera.strip.active == inFront {
      controls.transition(inFront ? .identity : .opacity)
    }
  }

  @ViewBuilder
  private var controls: some View {
    let strip = camera.strip
    let band = strip.active ? strip.band : PhotoRotationDial.defaultBandWidth
    GeometryReader { geometry in
      let normal = CGVector(dx: -sin(strip.layout.angle.radians), dy: cos(strip.layout.angle.radians))
      let atSide = abs(normal.dy) < 0.5
      let edgeLength = atSide ? geometry.size.height : geometry.size.width
      if strip.active, strip.visible, edgeLength >= PhotoStripLayout.width {
        let frame = geometry.frame(in: .global)
        let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
        let inset = min(center.y, radius + PhotoStripLayout.width / 2)
        let across = strip.layout.centerY.map { min(max($0 - frame.minY, inset), frame.height - inset) } ?? center.y
        let halfExtent = atSide ? center.x : center.y
        let axis = strip.layout.coordinate(CGPoint(x: frame.midX, y: frame.midY)) + halfExtent
        PhotoStripCard(strip: strip, photo: camera.backdropImage, placement: camera.placement)
          .rotationEffect(strip.layout.angle)
          .position(x: center.x + (halfExtent + band + 145) * normal.dx,
                    y: across + (halfExtent + band + 145) * normal.dy)
          .onChange(of: axis, initial: true) { _, rim in strip.setRim(rim) }
      }
      if band > 0 {
        PhotoRotationDial(
          rotation: camera.backdropRotation,
          onRotationChange: { camera.setBackdropRotation($0) },
          onCreaseCountChange: { camera.backdropCreaseCount = $0 },
          onReset: { camera.levelAndRecenterBackdrop() },
          innerSize: geometry.size,
          innerCornerRadius: radius, bandWidth: band,
          photoStrip: strip
        )
        .featureTip(FeatureTipDefinitions.AnchorID.photoRotationBelt, resolution: .touch)
        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        .allowsHitTesting(!strip.saving)
      }
    }
    .background {
      if strip.active, band > 0 {
        let shape = RotationBand(bandWidth: band, innerCornerRadius: radius)
        Canvas { context, size in
          let frame = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
          let paths = shape.paths(in: frame)
          context.fill(paths.band, with: .color(.black), style: FillStyle(eoFill: true))
          context.stroke(paths.outline, with: .color(.white.opacity(0.2)), lineWidth: 1)
        }
        .padding(-PhotoRotationDial.defaultBandWidth - 1)
        .allowsHitTesting(false)
      }
    }
  }
}

struct CanvasPromptSpace: View {
  let prompt: String?
  let id: UUID
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var height: CGFloat = 0

  var body: some View {
    VStack(spacing: 0) {
      if let prompt {
        InspirationPromptView(prompt: prompt)
          .id(id)
          .padding(.horizontal, 20)
          .padding(.top, 12)
          .padding(.bottom, 4)
          .transition(.opacity)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
      withAnimation(reduceMotion ? nil : .springFkingSatifying) { height = measured }
    }
    .modifier(PromptHeight(height: height))
    .clipped()
  }
}

// Lay out the glass at each height so the dial, its gesture and the strip all see the same edge.
private struct PromptHeight: ViewModifier, Animatable {
  var height: CGFloat
  var animatableData: CGFloat {
    get { height }
    set { height = newValue }
  }

  func body(content: Content) -> some View {
    content.frame(height: max(0, height), alignment: .top)
  }
}
