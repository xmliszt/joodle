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
  private var rendered: PhotoFaces.Input?
  var preparing: Bool { renderTask != nil }

  func inkForSave(at stop: PhotoStop) -> PhotoInk {
    guard stop == .kept, lockedInk == nil, let pending else { return ink }
    return pending.automaticInk()
  }

  func faces(matching input: PhotoFaces.Input, wiggling: Bool) -> PhotoFaces? {
    guard let rendered, (rendered.wiggle != nil) == wiggling else { return nil }
    var match = input
    match.wiggle = rendered.wiggle
    match.size = rendered.size
    match.scale = rendered.scale
    return match == rendered ? faces : nil
  }

  func select(_ stop: PhotoStop, ink savedInk: PhotoInk? = nil) {
    keepsInk = stop == .kept
    if let savedInk { ink = savedInk }
    lockedInk = keepsInk ? savedInk ?? lockedInk ?? (pending == nil ? ink : nil) : nil
  }

  func discardFaces() {
    renderTask?.cancel()
    renderTask = nil
    faces = nil
    rendered = nil
  }

  func prepare(_ input: PhotoFaces.Input?, deferred: Bool = false) {
    discardFaces()
    pending = input
    wiggle = input?.wiggle
    guard input != nil else {
      miniature = nil
      ink = .black
      keepsInk = false
      lockedInk = nil
      return
    }
    if !deferred { renderPending() }
  }

  /// Draw the pictures for another canvas or strip size while the page keeps its faces.
  func resize(to size: PhotoStripSize, scale: CGFloat) {
    guard var input = rendered else { return }
    renderTask?.cancel()
    renderTask = nil
    pending = nil
    guard input.size != size || input.scale != scale else { return }
    input.size = size
    input.scale = scale
    pending = input
    renderPending()
  }

  func renderPending() {
    guard !preparing, let input = pending else { return }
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
      rendered = input
      faces = result
      miniature = result.miniature
      ink = result.ink
      if keepsInk { lockedInk = result.ink }
    }
  }
}
