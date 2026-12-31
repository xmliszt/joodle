import SwiftUI

@MainActor @Observable
final class PhotoFaceCache {
  private(set) var faces: PhotoFaces?
  private(set) var miniature: PhotoFaces.Miniature?
  private(set) var wiggle: Int?
  private var pending: PhotoFaces.Input?
  private var renderTask: Task<Void, Never>?
  private var rendered: PhotoFaces.Input?
  var preparing: Bool { renderTask != nil }

  func faces(matching input: PhotoFaces.Input, wiggling: Bool) -> PhotoFaces? {
    guard let rendered, (rendered.wiggle != nil) == wiggling else { return nil }
    var match = input
    match.wiggle = rendered.wiggle
    return match == rendered ? faces : nil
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
      return
    }
    if !deferred { renderPending() }
  }

  func renderPending() {
    guard !preparing, let input = pending else { return }
    let render = Task.detached(priority: .userInitiated) { input.render() }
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
    }
  }
}
