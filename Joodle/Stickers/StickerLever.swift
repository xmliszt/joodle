import SwiftUI

struct StickerLever: View {
  @Binding var animated: Bool
  let image: UIImage
  let moving: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @GestureState private var drag: CGFloat?
  @State private var offset: CGFloat = 0

  private var progress: CGFloat { drag ?? (animated ? 1 : 0) }

  var body: some View {
    GeometryReader { proxy in
      let width = min(180, proxy.size.width * 0.43)
      HStack(spacing: 4) {
        endpoint(false)
        ZStack {
          RoundedRectangle(cornerRadius: 16)
            .fill(LinearGradient(colors: [.black.opacity(0.8), .gray, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom))
            .stroke(LinearGradient(colors: [.gray, .white], startPoint: .top, endPoint: .bottom), lineWidth: 2)
          film
            .padding(.horizontal, width * 0.095)
            .padding(.vertical, 4)
          ForEach([-1, 1], id: \.self) { sign in
            let light = sign == 1 ? progress : 0
            Circle()
              .fill(.black.opacity(0.6))
              .overlay(Circle().fill(.yellow.opacity(light)).shadow(color: .yellow.opacity(light), radius: 4))
              .frame(width: 7, height: 7)
              .offset(x: CGFloat(sign) * width * 0.445, y: -width * 0.09)
            Image(systemName: "minus.circle.fill")
              .font(.system(size: 8)).foregroundStyle(.gray.gradient)
              .accessibilityHidden(true)
              .rotationEffect(.degrees(42))
              .offset(x: CGFloat(sign) * width * 0.445, y: width * 0.09)
          }
          Circle()
            .fill(.brown.gradient)
            .stroke(.black.opacity(0.6))
            .frame(width: width * 0.13)
            .overlay(Circle().fill(.gray.gradient).frame(width: width * 0.055))
          Image(decorative: "StickerHandle")
            .resizable()
            .frame(width: width * 0.5, height: width * 0.132)
            .clipShape(Capsule())
            .offset(x: -width * 0.184)
            .rotation3DEffect(.degrees(180 * progress), axis: (0, 1, 0), perspective: 0.18)
            .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
        }
        .frame(width: width, height: width * 0.32)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .updating($drag) { value, state, _ in
            guard !reduceMotion else { return }
            state = min(1, max(0, (value.location.x / width - 0.14) / 0.72))
          }
          .onEnded { value in select(value.location.x >= width / 2) })
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
        endpoint(true)
      }
      .frame(height: proxy.size.height)
    }
    .frame(height: 62)
    .task(id: moving && !reduceMotion && progress > 0) {
      guard moving && !reduceMotion && progress > 0 else {
        if progress == 0 { offset = 0 }
        return
      }
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(33))
        guard !Task.isCancelled else { return }
        offset = (offset + progress * 0.048).truncatingRemainder(dividingBy: 1)
      }
    }
  }

  private var film: some View {
    ZStack {
      Color(white: 0.12)
      Color.brown.opacity(progress)
      GeometryReader { proxy in
        let side = proxy.size.width / 4
        HStack(spacing: 0) {
          ForEach(0..<5, id: \.self) { _ in
            VStack(spacing: 2) {
              perforations
              Image(uiImage: image)
                .renderingMode(.template)
                .resizable().scaledToFit()
                .foregroundStyle(.black.opacity(0.64))
                .padding(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                  Color(white: 0.51)
                  LinearGradient(colors: [.orange, Color(white: 1), .orange], startPoint: .top, endPoint: .bottom)
                    .opacity(progress)
                }
                .clipShape(.rect(cornerRadius: 2))
                .padding(.horizontal, 1)
              perforations
            }
            .frame(width: side)
          }
        }
        .offset(x: side * (offset - 1))
      }
      .padding(.vertical, 2)
      Capsule().fill(.black.opacity(0.65)).frame(height: 4)
    }
    .clipShape(.rect(cornerRadius: 5))
  }

  private var perforations: some View {
    HStack(spacing: 3) {
      ForEach(0..<3, id: \.self) { _ in
        RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.6 + 0.4 * progress))
      }
    }
    .frame(height: 4)
    .padding(.horizontal, 2)
  }

  private func select(_ value: Bool) {
    guard value != animated else { return }
    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { animated = value }
    Haptic.play()
  }

  private func endpoint(_ value: Bool) -> some View {
    Button { select(value) } label: {
      Text(value ? "Animated" : "Still")
        .font(.subheadline.weight(value == animated ? .bold : .medium))
        .lineLimit(1).minimumScaleFactor(0.55)
        .foregroundStyle(value == animated ? Color.primary : .secondary)
        .overlay(alignment: .bottom) {
          if value == animated {
            Capsule().fill(Color.appAccent).frame(width: 20, height: 3).offset(y: 7)
          }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(value == animated ? .isSelected : [])
  }
}
