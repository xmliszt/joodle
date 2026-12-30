import SwiftUI

@MainActor @Observable
final class PhotoFaceCache {
  private(set) var faces: PhotoFaces?
  private(set) var miniature: PhotoFaces.Miniature?
  private(set) var wiggle: Int?
  private(set) var ink: PhotoInk = .black
  private var keepsInk = false
  private var lockedInk: PhotoInk?
  private var renderTask: Task<Void, Never>?
  var preparing: Bool { renderTask != nil }

  func select(_ stop: PhotoStop, ink savedInk: PhotoInk? = nil) {
    keepsInk = stop == .kept
    if let savedInk { ink = savedInk }
    lockedInk = keepsInk ? savedInk ?? (preparing ? nil : ink) : nil
  }

  func discardFaces() {
    renderTask?.cancel()
    renderTask = nil
    faces = nil
  }

  func prepare(_ input: PhotoFaces.Input?) {
    discardFaces()
    wiggle = input?.wiggle
    guard let input else {
      miniature = nil
      ink = .black
      keepsInk = false
      lockedInk = nil
      return
    }
    let fixedInk = lockedInk
    let render = Task.detached(priority: .userInitiated) { input.render(ink: fixedInk) }
    renderTask = Task {
      let result = await withTaskCancellationHandler {
        await render.value
      } onCancel: {
        render.cancel()
      }
      guard !Task.isCancelled else { return }
      renderTask = nil
      guard let result else { return }
      faces = result
      miniature = result.miniature
      ink = result.ink
      if keepsInk { lockedInk = result.ink }
    }
  }
}
