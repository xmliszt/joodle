import SwiftUI

struct StickerPreview: View {
  let drawingData: Data
  let onAdd: (StickerAddition) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var finish = StickerFinish.original
  @State private var renderer: StickerRenderer?
  @State private var previews: [StickerFinish: UIImage] = [:]
  @State private var failed = false
  @State private var loading = true

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        RoundedRectangle(cornerRadius: 24)
          .fill(Color(uiColor: .secondarySystemBackground).gradient)
          .aspectRatio(1.36, contentMode: .fit)
          .overlay {
            if let image = previews[finish], let renderer {
              Group {
                if finish == .shiny && !reduceMotion && scenePhase == .active {
                  ShinyPreview(renderer: renderer)
                } else {
                  Image(uiImage: image).resizable().scaledToFit()
                }
              }
              .padding(10)
              .shadow(color: .black.opacity(finish == .original ? 0 : 0.16), radius: 3, y: 3)
            } else if loading {
              ProgressView()
            }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(finish.label)

        let columns = typeSize.isAccessibilitySize ? 2 : 5
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns)) {
          ForEach(StickerFinish.allCases, id: \.self) { option in
            Button {
              finish = option
              failed = false
            } label: {
              VStack(spacing: 5) {
                if let image = previews[option] {
                  Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxHeight: 60)
                    .accessibilityHidden(true)
                }
                Text(option.title)
                  .font(.caption.weight(.medium))
                  .minimumScaleFactor(0.8)
              }
              .padding(.horizontal, 3)
              .padding(.vertical, 8)
              .frame(maxWidth: .infinity, minHeight: 44)
              .background(Color.appAccent.opacity(finish == option ? 0.07 : 0))
              .clipShape(.rect(cornerRadius: 14))
              .overlay {
                if finish == option {
                  RoundedRectangle(cornerRadius: 14).strokeBorder(Color.appAccent, lineWidth: 2)
                }
              }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(finish == option ? .isSelected : [])
          }
        }
        .disabled(renderer == nil)

        if failed {
          Text("Couldn’t add sticker.").foregroundStyle(.red)
        } else {
          Text("Only this drawing is added to Stickers.")
            .foregroundStyle(.secondary)
        }
        Button(action: save) {
          Text(failed ? "Retry" : "Add to Joodle Stickers")
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.appAccent, in: Capsule())
            .foregroundStyle(.appAccentContrast)
        }
        .disabled(loading)
      }
      .multilineTextAlignment(.center)
      .padding(16)
      .frame(maxWidth: 450)
      .frame(maxWidth: .infinity)
    }
    .scrollBounceBehavior(.basedOnSize)
    .safeAreaInset(edge: .top, spacing: 0) {
      HStack {
        Color.clear.frame(width: 44, height: 44)
        Spacer()
        Text("Joodle Stickers")
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark")
            .frame(width: 44, height: 44)
            .background(.quaternary, in: Circle())
        }
        .accessibilityLabel("Done")
        .foregroundStyle(.primary)
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 16)
      .padding(.top, 16)
      .frame(maxWidth: 450)
      .background(Color.backgroundColor)
    }
    .background(Color.backgroundColor)
    .task { await prepare() }
  }

  private func prepare() async {
    loading = true
    failed = false
    defer { loading = false }
    do {
      let data = drawingData
      let result = try await Task.detached(priority: .userInitiated) {
        let renderer = try StickerRenderer(drawingData: data)
        let previews = Dictionary(uniqueKeysWithValues: StickerFinish.allCases.map {
          ($0, renderer.image(for: $0))
        })
        return (renderer, previews)
      }.value
      renderer = result.0
      previews = result.1
    } catch {
      failed = true
    }
  }

  private func save() {
    guard let image = previews[finish] else {
      Task { await prepare() }
      return
    }
    do {
      let sticker = try StickerCollection().add(image, finish: finish)
      onAdd(StickerAddition(sticker: sticker, image: image))
    } catch {
      failed = true
    }
  }
}

private struct ShinyPreview: View {
  let renderer: StickerRenderer
  @ObservedObject private var motion = MotionManager.shared

  var body: some View {
    let tilt = 1.1 * motion.gravityX * -motion.gravityY
    Image(uiImage: renderer.image(for: .shiny, reflection: max(-0.55, min(0.55, tilt))))
      .resizable()
      .scaledToFit()
      .onAppear { motion.startUpdates() }
      .onDisappear { motion.stopUpdates() }
  }
}
