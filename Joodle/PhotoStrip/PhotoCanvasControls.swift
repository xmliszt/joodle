import SwiftUI

struct PhotoCanvasControls: View {
  @ObservedObject var camera: CameraReferenceContext
  let radius: CGFloat

  var body: some View {
    GeometryReader { geometry in
      PhotoRotationDial(
        rotation: camera.backdropRotation,
        onRotationChange: { camera.setBackdropRotation($0) },
        onReset: { camera.levelAndRecenterBackdrop() },
        innerSize: geometry.size,
        innerCornerRadius: radius
      )
      .featureTip(FeatureTipDefinitions.AnchorID.photoRotationBelt, resolution: .touch)
      .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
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
