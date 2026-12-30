import SwiftUI

@MainActor @Observable
final class PhotoFaceCache {
  private(set) var faces: PhotoFaces?
  private(set) var ink: PhotoInk = .black
  private var renderTask: Task<Void, Never>?

  func prepare(_ input: PhotoFaces.Input?) {
    renderTask?.cancel()
    faces = nil
    guard let input else { return }
    let render = Task.detached(priority: .userInitiated) { input.render() }
    renderTask = Task {
      let result = await withTaskCancellationHandler {
        await render.value
      } onCancel: {
        render.cancel()
      }
      guard !Task.isCancelled, let result else { return }
      faces = result
      ink = result.ink
    }
  }
}
