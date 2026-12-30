import SwiftUI

@MainActor @Observable
final class PhotoFaceCache {
  private(set) var faces: PhotoFaces?
  private(set) var miniature: PhotoFaces.Miniature?
  private(set) var wiggle: Int?
  private(set) var ink: PhotoInk = .black
  private var keepsInk = false
  private var lockedInk: PhotoInk?
  private var pending: PhotoFaces.Input?
  private var renderTask: Task<Void, Never>?
  var preparing: Bool { renderTask != nil }

  func inkForSave(at stop: PhotoStop) -> PhotoInk {
    guard stop == .kept, lockedInk == nil, let pending else { return ink }
    return pending.automaticInk()
  }

  func select(_ stop: PhotoStop, ink savedInk: PhotoInk? = nil) {
    keepsInk = stop == .kept
    if let savedInk { ink = savedInk }
    lockedInk = keepsInk ? savedInk ?? (pending == nil ? ink : nil) : nil
  }

  func discardFaces() {
    renderTask?.cancel()
    renderTask = nil
    faces = nil
  }

  func prepare(_ input: PhotoFaces.Input?) {
    discardFaces()
    pending = input
    wiggle = input?.wiggle
    miniature = nil
    guard let input else {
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
      pending = nil
      faces = result
      miniature = result.miniature
      ink = result.ink
      if keepsInk { lockedInk = result.ink }
    }
  }
}
