import SwiftUI

struct StickerPreview: View {
  let source: StickerSource
  let onAdd: (StickerAddition) -> Void

  @Environment(\.self) private var environment
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var previews: StickerPreviews?
  @State private var animation = StickerAnimationPreview()
  @State private var playing = false
  @State private var frame: UIImage?
  @State private var saveFailed = false
  @State private var unreadable = false

  private var finish: StickerFinish { animation.finish }

  static func foreground(for fill: Color.Resolved) -> Color {
    let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
    return luminance > 0.179 ? .black : .white
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        RoundedRectangle(cornerRadius: 24)
          .fill(Color(uiColor: .secondarySystemBackground).gradient)
          .aspectRatio(1.36, contentMode: .fit)
          .overlay {
            if let previews, let image = previews.images[finish] {
              Group {
                if playing, let frame {
                  Image(uiImage: frame).resizable().scaledToFit()
                } else if finish == .shiny && !reduceMotion && scenePhase == .active {
                  ShinyPreview(foil: previews.foil, mask: previews.mask)
                    .aspectRatio(1, contentMode: .fit)
                    .onAppear { MotionManager.shared.startUpdates() }
                    .onDisappear { MotionManager.shared.stopUpdates() }
                } else {
                  Image(uiImage: image).resizable().scaledToFit()
                }
              }
              .padding(10)
              .shadow(color: .black.opacity(finish == .original ? 0 : 0.16), radius: 3, y: 3)
            } else if unreadable {
              Text("Couldn’t read this drawing.").padding()
            } else {
              ProgressView()
            }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(unreadable ? String(localized: "Couldn’t read this drawing.") : finish.label)

        if let previews {
          finishPicker(previews)
          animationControls
            .frame(minHeight: 44)
            .task(id: animation.id, priority: .utility) { [request = animation] in
              guard request.eligibility == nil else { return }
              let result = await request.check(source)
              animation.complete(result, for: request.id)
            }
          saveButton
            .disabled(!animation.canSave)
            .opacity(animation.canSave ? 1 : 0.5)
        }
      }
      .multilineTextAlignment(.center)
      .padding(16)
      .frame(maxWidth: 450)
      .frame(maxWidth: .infinity)
    }
    .scrollBounceBehavior(.basedOnSize)
    .safeAreaInset(edge: .top, spacing: 0) { header }
    .background(Color.backgroundColor)
    .task(id: source.id) { await prepare() }
    .onChange(of: animation.ready) {
      playing = animation.shouldAutoplay(reduceMotion: reduceMotion, scenePhase: scenePhase)
    }
    .task(id: playing) {
      guard playing, let result = animation.selected else { return }
      if let playback = StickerAnimation.Playback(result) {
        for index in 0..<result.frameCount {
          guard let image = await playback.frame(at: index), !Task.isCancelled else { break }
          frame = image
          try? await Task.sleep(for: .seconds(result.frameDuration))
        }
      }
      if !Task.isCancelled { playing = false }
    }
    .onChange(of: playing) { if !playing { frame = nil } }
    .onChange(of: scenePhase) { playing = false }
    .onChange(of: reduceMotion) { playing = false }
  }

  @ViewBuilder
  private var animationControls: some View {
    switch animation.eligibility {
    case nil:
      ProgressView()
        .accessibilityLabel("Checking animation availability")
    case .failure(let reason):
      Label(reason.message, systemImage: "info.circle")
        .font(.subheadline)
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reason.message)
    case .success:
      HStack {
        Toggle("Animate strokes", isOn: Binding(
          get: { animation.enabled },
          set: { [id = animation.id] enabled in
            guard animation.id == id else { return }
            animation.enabled = enabled
            saveFailed = false
          }
        ))
        .multilineTextAlignment(.leading)
        if animation.enabled {
          Button {
            playing.toggle()
          } label: {
            Image(systemName: playing ? "stop.fill" : "play.fill")
              .frame(width: 44, height: 44)
              .background(.quaternary, in: Circle())
          }
          .accessibilityLabel(playing ? "Stop animation" : "Play animation")
        }
      }
    }
  }

  private func finishPicker(_ previews: StickerPreviews) -> some View {
    let columns = typeSize >= .accessibility3 ? 1 : (typeSize.isAccessibilitySize ? 2 : 5)
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns)) {
      ForEach(StickerFinish.allCases, id: \.self) { option in
        Button {
          guard option != finish else { return }
          playing = false
          frame = nil
          animation = StickerAnimationPreview(finish: option, enabled: animation.enabled)
          saveFailed = false
        } label: {
          VStack(spacing: 5) {
            if let image = previews.images[option] {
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
          .background(Color(uiColor: .secondarySystemBackground))
          .clipShape(.rect(cornerRadius: 14))
          .overlay(alignment: .topTrailing) {
            if finish == option {
              RoundedRectangle(cornerRadius: 14).strokeBorder(Color.appAccent, lineWidth: 2)
              Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .bold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.backgroundColor, Color.textColor)
                .background(.background, in: Circle())
                .padding(3)
                .accessibilityHidden(true)
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(finish == option ? .isSelected : [])
      }
    }
  }

  @ViewBuilder
  private var saveButton: some View {
    if saveFailed {
      Text("Couldn’t add sticker.").foregroundStyle(.red)
    }
    Button(action: save) {
      Text(saveFailed ? "Retry" : animation.addTitle)
        .font(.headline)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(Color.appAccent, in: Capsule())
        .foregroundStyle(Self.foreground(for: Color.appAccent.resolve(in: environment)))
    }
  }

  private var header: some View {
    HStack {
      if !typeSize.isAccessibilitySize {
        Color.clear.frame(width: 44, height: 44)
        Spacer()
      }
      Text("Joodle Stickers")
        .font(.headline)
        .lineLimit(2)
        .minimumScaleFactor(0.65)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      Button {
        dismiss()
      } label: {
        Image(systemName: "xmark")
          .font(.appFont(size: 18))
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

  private func prepare() async {
    do {
      let result = try await StickerPreviews.render(source)
      try Task.checkCancellation()
      previews = result
    } catch {
      guard !Task.isCancelled else { return }
      unreadable = true
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t read this drawing."))
    }
  }

  private func save() {
    guard let image = previews?.images[finish] else { return }
    do {
      let collection = try StickerCollection()
      let sticker: SavedSticker
      if animation.enabled {
        guard let result = animation.selected else { return }
        sticker = try collection.add(result)
      } else {
        sticker = try collection.add(image, finish: finish)
      }
      onAdd(StickerAddition(sticker: sticker, image: image))
    } catch {
      saveFailed = true
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t add sticker."))
    }
  }
}

struct StickerAnimationPreview {
  typealias Eligibility = Result<StickerAnimation, StickerAnimation.Failure>

  let id = UUID()
  let finish: StickerFinish
  var enabled: Bool
  private(set) var eligibility: Eligibility?

  init(finish: StickerFinish = .original, enabled: Bool = false) {
    self.finish = finish
    self.enabled = enabled
  }

  func check(_ source: StickerSource) async -> Eligibility {
    do {
      return .success(try await StickerAnimation.render(source, finish: finish))
    } catch StickerAnimation.Failure.tooComplex {
      return .failure(.tooComplex)
    } catch StickerAnimation.Failure.noMovement {
      return .failure(.noMovement)
    } catch {
      return .failure(.encoding)
    }
  }

  mutating func complete(_ result: Eligibility, for request: UUID) {
    guard !Task.isCancelled, request == id else { return }
    if case .success(let animation) = result, animation.finish != finish { return }
    if case .failure = result { enabled = false }
    eligibility = result
  }

  var selected: StickerAnimation? {
    guard enabled, case .success(let result) = eligibility else { return nil }
    return result
  }

  var ready: Bool { selected != nil }
  var canSave: Bool { !enabled || ready }

  var addTitle: LocalizedStringKey {
    if case .failure = eligibility { return "Add still sticker" }
    return "Add to Joodle Stickers"
  }

  func shouldAutoplay(reduceMotion: Bool, scenePhase: ScenePhase) -> Bool {
    ready && !reduceMotion && scenePhase == .active
  }
}

private extension StickerAnimation.Failure {
  var message: String {
    switch self {
    case .tooComplex: String(localized: "Too detailed to animate")
    case .noMovement: String(localized: "A single dot can’t be animated")
    case .encoding: String(localized: "Animation unavailable")
    }
  }
}

struct StickerPreviews {
  let images: [StickerFinish: UIImage]
  let foil: UIImage
  let mask: UIImage

  @concurrent
  static func render(_ source: StickerSource) async throws -> StickerPreviews {
    let renderer = try StickerRenderer(drawingData: source.drawingData, inkColor: source.ink)
    var images: [StickerFinish: UIImage] = [:]
    for finish in StickerFinish.allCases {
      try Task.checkCancellation()
      images[finish] = renderer.image(for: finish)
    }
    try Task.checkCancellation()
    return StickerPreviews(images: images, foil: renderer.image(for: .shiny, reflection: nil), mask: renderer.reflectionMask())
  }
}
