//
//  PhotoReplayView.swift
//  Joodle
//

import SwiftUI

/// A still photo with its lines moving on it, as in the exported video.
struct PhotoReplayView: View {
  let drawing: Data
  let photo: CGImage
  /// The color of the lines, which take its light shade.
  let color: Color
  /// If `true`, the lines are drawn again and again. If `false`, all of them show.
  let replays: Bool

  @Environment(\.userPreferences) private var userPreferences
  @Environment(\.forcesWiggleAnimation) private var forcesWiggleAnimation
  @State private var start = Date()

  private var wiggles: Bool {
    forcesWiggleAnimation || (userPreferences.enableWigglyStrokes && SubscriptionManager.shared.hasPremiumAccess)
  }

  var body: some View {
    let paths = DrawingPathCache.shared.getPathsWithMetadata(for: drawing)
    let config = DrawingAnimationConfig.video
    let duration = config.calculateStrokeTiming(for: paths).totalDuration
    TimelineView(.animation(minimumInterval: replays ? config.frameDuration : WigglyStroke.boilInterval, paused: !replays && !wiggles)) { timeline in
      Canvas { context, size in
        let elapsed = timeline.date.timeIntervalSince(start)
        let progress = elapsed.truncatingRemainder(dividingBy: duration) / duration
        let strokes = AnimatedDrawingRenderer.strokes(
          of: paths, progress: replays ? DrawingAnimationConfig.applyEaseOut(progress) : 1, config: config,
          wiggleFrame: wiggles ? WigglyStroke.frameIndex(at: elapsed) : nil)
        context.withCGContext { context in
          context.scaleBy(x: size.width / CANVAS_SIZE, y: size.height / CANVAS_SIZE)
          context.strokeOnPhoto(AnimatedDrawingRenderer.path(of: strokes), color: UIColor(color).onPhoto.cgColor)
        }
      }
    }
    .background(Image(decorative: photo, scale: 1).resizable().interpolation(.high))
  }
}
