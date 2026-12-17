import SwiftUI

struct StickerAddition {
  let sticker: SavedSticker
  let image: UIImage
}

struct StickerConfirmation: View {
  @Binding var addition: StickerAddition?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      if let addition {
        StickerReceipt(addition: addition) { self.addition = nil }
          .id(addition.sticker.id)
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 16))
            .combined(with: .scale(scale: 0.96, anchor: .bottom)))
      }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
    .animation(animation, value: addition?.sticker.id)
  }

  private var animation: Animation {
    if reduceMotion { return .easeOut(duration: 0.15) }
    return addition == nil ? .easeOut(duration: 0.18) : .spring(duration: 0.3, bounce: 0.18)
  }
}

private struct StickerReceipt: View {
  let addition: StickerAddition
  let dismiss: () -> Void
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var failed = false
  @AccessibilityFocusState private var focused: Bool

  var body: some View {
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8))
      : AnyLayout(HStackLayout(spacing: 12))
    layout {
      Image(uiImage: addition.image)
        .resizable()
        .scaledToFit()
        .frame(width: 44, height: 44)
        .rotationEffect(.degrees(-8))
        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        .overlay(alignment: .bottomTrailing) {
          Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, failed ? Color.red : Color.green)
            .font(.system(size: 16, weight: .bold))
            .background(.background, in: Circle())
        }
        .accessibilityHidden(true)

      Text(failed ? "Couldn’t remove sticker." : "Added to Joodle Stickers")
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(typeSize.isAccessibilitySize ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityFocused($focused)

      Button(action: undo) {
        Text(failed ? "Retry" : "Undo")
          .font(.subheadline.weight(.semibold))
          .padding(.horizontal, 14)
          .frame(minHeight: 34)
          .background(Color.primary.opacity(0.07), in: Capsule())
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
      .foregroundStyle(.primary)
      .layoutPriority(1)

      if failed {
        Button(action: dismiss) {
          Image(systemName: "xmark")
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityLabel("Done")
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background {
      let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
      if #available(iOS 26.0, *) {
        Color.clear.glassEffect(.regular, in: shape)
      } else {
        shape.fill(.regularMaterial)
          .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
      }
    }
    .frame(maxWidth: 410)
    .accessibilityAction(.escape, dismiss)
    .onAppear {
      Haptic.play()
      focused = true
    }
    .task(id: scenePhase) {
      guard scenePhase == .active else { return }
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled && !voiceOver && !failed { dismiss() }
    }
  }

  private func undo() {
    do {
      try StickerCollection().remove(addition.sticker)
      Haptic.play()
      dismiss()
    } catch {
      failed = true
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t remove sticker."))
    }
  }
}
