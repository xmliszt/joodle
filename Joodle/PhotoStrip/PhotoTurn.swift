import SwiftUI

struct PhotoTurn: View {
  let strip: PhotoStrip
  let input: PhotoFaces.Input
  let wiggle: Bool

  var body: some View {
    ZStack {
      if strip.moving, let faces = strip.cache.faces {
        PhotoFlap(faces: faces, progress: strip.progress, blend: strip.blend)
      }
    }
    .allowsHitTesting(false)
    .onChange(of: input, initial: true) { _, _ in snapshot() }
    .onChange(of: wiggle) { _, _ in snapshot() }
    .onChange(of: strip.settled) { previous, _ in
      if previous == .kept { snapshot() }
    }
    .onChange(of: strip.moving) { _, moving in
      guard moving else { return }
      if wiggle, strip.cache.wiggle != phase {
        snapshot()
        return
      }
      guard strip.cache.faces == nil else { return }
      strip.waitForFaces()
      if !strip.cache.preparing { snapshot() }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      if !strip.moving { strip.cache.discardFaces() }
    }
  }

  private func snapshot() {
    var value = input
    value.wiggle = wiggle ? phase : nil
    strip.cache.prepare(value)
    if strip.moving { strip.waitForFaces() }
  }

  private var phase: Int { WigglyStroke.frameIndex(at: Date.timeIntervalSinceReferenceDate) }
}
