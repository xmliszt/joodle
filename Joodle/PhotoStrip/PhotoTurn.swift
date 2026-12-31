import SwiftUI

struct PhotoTurn: View {
  let strip: PhotoStrip
  let input: PhotoFaces.Input
  let wiggle: Bool

  var body: some View {
    ZStack {
      if let faces = strip.cache.faces(matching: input, wiggling: wiggle) {
        PhotoFlap(faces: faces, progress: strip.progress, blend: strip.blend, edge: strip.layout.edge)
          .opacity(strip.moving ? 1 : 0)
      }
    }
    .allowsHitTesting(false)
    .onChange(of: input, initial: true) { _, input in
      if strip.cache.faces(matching: input, wiggling: wiggle) == nil {
        snapshot()
      } else {
        strip.cache.resize(to: input.size, scale: input.scale)
      }
    }
    .onChange(of: wiggle) { _, enabled in
      if (strip.cache.wiggle != nil) != enabled { snapshot() }
    }
    .onChange(of: strip.settled) { previous, _ in
      if previous == .kept { snapshot() }
    }
    .onChange(of: strip.moving) { _, moving in
      guard moving, strip.cache.faces == nil else { return }
      if strip.cache.preparing { strip.waitForFaces() } else { snapshot() }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      if !strip.moving { strip.cache.discardFaces() }
    }
  }

  func snapshot() {
    var value = input
    value.wiggle = wiggle ? WigglyStroke.frameIndex(at: Date.timeIntervalSinceReferenceDate) : nil
    strip.cache.prepare(value, deferred: strip.adjusting && !strip.moving && !strip.saving)
    if strip.moving { strip.waitForFaces() }
  }
}
