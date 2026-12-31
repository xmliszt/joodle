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
    match.size = rendered.size
    match.scale = rendered.scale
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
    let prints = Task.detached(priority: .userInitiated) { input.miniature() }
    let render = Task.detached(priority: .userInitiated) { input.render() }
    renderTask = Task {
      let (result, drawn) = await withTaskCancellationHandler {
        let drawn = await prints.value
        // The prints are ready first, and a strip that comes out with a photo already shows them.
        // For another size they wait for the faces, because going back to the old size stops both.
        if faces == nil, let drawn, !Task.isCancelled { miniature = drawn }
        return (await render.value, drawn)
      } onCancel: {
        prints.cancel()
        render.cancel()
      }
      guard !Task.isCancelled else { return }
      renderTask = nil
      guard let result, let drawn else { return }
      pending = nil
      rendered = input
      faces = result
      miniature = drawn
    }
  }
}
