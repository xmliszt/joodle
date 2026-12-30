import SwiftUI

struct PhotoTurn: View {
  let strip: PhotoStrip
  let input: PhotoFaces.Input
  let wiggle: Bool
  @State private var phase: Int?

  var body: some View {
    var snapshot = input
    snapshot.wiggle = wiggle ? phase : nil
    return ZStack {
      if strip.moving, let faces = strip.cache.faces {
        PhotoFlap(faces: faces, progress: strip.progress, blend: strip.reduced ? strip.blend : nil)
      }
    }
    .allowsHitTesting(false)
    .onChange(of: snapshot, initial: true) { _, value in strip.cache.prepare(value) }
    .onChange(of: strip.moving) { _, moving in
      if moving && strip.cache.faces == nil { strip.cache.prepare(snapshot) }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
      if !strip.moving { strip.cache.discardFaces() }
    }
    .task(id: wiggle && !strip.moving && !strip.saving) {
      guard wiggle, !strip.moving, !strip.saving else { return }
      while !Task.isCancelled {
        phase = WigglyStroke.frameIndex(at: Date.timeIntervalSinceReferenceDate)
        do { try await Task.sleep(for: .seconds(WigglyStroke.boilInterval)) }
        catch { return }
      }
    }
  }
}
