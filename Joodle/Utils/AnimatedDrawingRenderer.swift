//
//  AnimatedDrawingRenderer.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import SwiftUI
import UIKit

/// Renders individual frames of an animated drawing for export
class AnimatedDrawingRenderer {
  typealias Stroke = (path: Path, isDot: Bool)

  /// Return the strokes drawn at `progress`, the last one up to where the pen is.
  /// - Parameter wiggleFrame: When non-nil, jitter every stroke for this boil frame so
  ///   exported video matches the in-app wigglypaint effect. Pass nil to draw
  ///   the strokes straight.
  static func strokes(
    of pathsWithMetadata: [PathWithMetadata], progress: CGFloat, config: DrawingAnimationConfig, wiggleFrame: Int?
  ) -> [Stroke] {
    let timingInfo = config.calculateStrokeTiming(for: pathsWithMetadata)
    let currentElapsedTime = progress * CGFloat(timingInfo.totalDuration)

    return pathsWithMetadata.enumerated().compactMap { index, pathWithMetadata in
      let strokeStartTime: CGFloat = index == 0 ? 0 : CGFloat(timingInfo.cumulativeEndTimes[index - 1])
      let strokeEndTime = CGFloat(timingInfo.cumulativeEndTimes[index])

      // Skip paths that haven't started yet
      guard currentElapsedTime > strokeStartTime else { return nil }

      // How much of this stroke is drawn
      let pathProgress = currentElapsedTime < strokeEndTime
        ? min(1.0, max(0.0, (currentElapsedTime - strokeStartTime) / CGFloat(timingInfo.durations[index])))
        : 1.0

      // Jittered for this boil frame when wiggling, otherwise the cached path,
      // in which a dot is an ellipse to fill.
      let isDot = pathWithMetadata.metadata.isDot
      let basePath: Path = wiggleFrame.map {
        WigglyStroke.path(points: pathWithMetadata.path.strokePoints(isDot: isDot), isDot: isDot, frame: $0)
      } ?? pathWithMetadata.path

      // Dots appear when > 50%
      if isDot { return pathProgress > 0.5 ? (basePath, true) : nil }
      return (basePath.trimmedPath(from: 0, to: pathProgress), false)
    }
  }

  /// Render a single drawing frame at a specific progress value
  /// - Parameters:
  ///   - pathsWithMetadata: The decoded paths with metadata
  ///   - progress: Animation progress from 0.0 to 1.0
  ///   - size: Output image size in pixels
  ///   - foregroundColor: Color for the strokes
  ///   - config: Animation configuration
  ///   - wiggleFrame: The boil frame, or nil to draw the strokes straight
  ///   - picture: A `.replay` photo to draw under the strokes, which then get a white outline; a finished picture is ignored
  /// - Returns: Rendered frame as UIImage
  func renderDrawingFrame(
    pathsWithMetadata: [PathWithMetadata],
    progress: CGFloat,
    size: CGSize,
    foregroundColor: UIColor,
    config: DrawingAnimationConfig,
    wiggleFrame: Int? = nil,
    picture: ShareCardPicture? = nil
  ) -> UIImage? {
    guard !pathsWithMetadata.isEmpty else { return nil }

    let strokes = Self.strokes(of: pathsWithMetadata, progress: progress, config: config, wiggleFrame: wiggleFrame)

    // Scale from CANVAS_SIZE (342x342) to output size
    let canvasScale = size.width / CANVAS_SIZE

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = false

    let renderer = UIGraphicsImageRenderer(size: size, format: format)

    return renderer.image { context in
      let cgContext = context.cgContext

      if case .replay(let photo) = picture {
        UIImage(cgImage: photo).draw(in: CGRect(origin: .zero, size: size))
        cgContext.scaleBy(x: canvasScale, y: canvasScale)
        cgContext.strokeOnPhoto(Self.path(of: strokes), color: foregroundColor.cgColor)
        return
      }

      // Scale context
      cgContext.scaleBy(x: canvasScale, y: canvasScale)

      // Set drawing properties
      cgContext.setStrokeColor(foregroundColor.cgColor)
      cgContext.setFillColor(foregroundColor.cgColor)
      cgContext.setLineCap(.round)
      cgContext.setLineJoin(.round)
      cgContext.setLineWidth(DRAWING_LINE_WIDTH)

      for stroke in strokes {
        cgContext.addPath(stroke.path.cgPath)
        if stroke.isDot {
          cgContext.fillPath()
        } else {
          cgContext.strokePath()
        }
      }
    }
  }

  /// Render a complete card frame using SwiftUI views to match MinimalView/ExcerptView exactly
  /// - Parameters:
  ///   - drawingImage: Pre-rendered drawing image for this frame
  ///   - entry: The day entry
  ///   - date: The date for the entry
  ///   - style: The share card style
  ///   - colorScheme: Color scheme for rendering
  ///   - showWatermark: Whether to show watermark
  /// - Returns: Rendered card frame as UIImage
  @MainActor
  func renderCardFrame(
    drawingImage: UIImage,
    entry: DayEntry,
    date: Date,
    style: ShareCardStyle,
    colorScheme: ColorScheme,
    showWatermark: Bool
  ) -> UIImage {
    let cardSize = style.cardSize
    let cardBackground = colorScheme == .dark ? Color.black : Color.white

    // Create the appropriate card view based on style
    let cardView: AnyView

    if style.includesExcerpt {
      cardView = AnyView(
        AnimatedExcerptCardView(
          entry: entry,
          date: date,
          drawingImage: drawingImage,
          cardSize: cardSize,
          showWatermark: showWatermark,
          animateDrawing: false,
          looping: false
        )
        .environment(\.colorScheme, colorScheme)
      )
    } else {
      cardView = AnyView(
        AnimatedMinimalCardView(
          entry: entry,
          drawingImage: drawingImage,
          cardSize: cardSize,
          showWatermark: showWatermark,
          animateDrawing: false,
          looping: false
        )
        .environment(\.colorScheme, colorScheme)
      )
    }

    let wrappedView = cardView
      .frame(width: cardSize.width, height: cardSize.height)
      .background(cardBackground)

    return renderSwiftUIView(wrappedView, size: cardSize)
  }

  /// Render a SwiftUI view to UIImage
  @MainActor
  private func renderSwiftUIView<V: View>(_ view: V, size: CGSize) -> UIImage {
    let controller = UIHostingController(rootView: view)
    controller.view.bounds = CGRect(origin: .zero, size: size)
    controller.view.backgroundColor = .clear

    // Disable safe area insets to prevent Y-offset
    controller.safeAreaRegions = []

    // Add to a temporary window to ensure the view is in a window hierarchy
    let window = UIWindow(frame: CGRect(origin: .zero, size: size))
    window.rootViewController = controller
    window.isHidden = false

    // Force layout
    controller.view.setNeedsLayout()
    controller.view.layoutIfNeeded()

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = true

    let renderer = UIGraphicsImageRenderer(size: size, format: format)
    let image = renderer.image { context in
      controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
    }

    // Clean up window
    window.isHidden = true
    window.rootViewController = nil

    return image
  }

  /// The frames of a video. Each is rendered when asked for, so that only one is in memory.
  struct CardFrames {
    let count: Int
    let image: @MainActor (Int) -> UIImage?
  }

  /// Return the card frames for the animation
  /// - Parameters:
  ///   - entry: The day entry
  ///   - date: The date for the entry
  ///   - style: The share card style
  ///   - colorScheme: Color scheme for rendering
  ///   - showWatermark: Whether to show watermark
  ///   - pictures: The kept photo of the drawing, when it has one
  /// - Returns: The frames, or nil when there is no drawing
  @MainActor
  func cardFrames(
    entry: DayEntry,
    date: Date,
    style: ShareCardStyle,
    colorScheme: ColorScheme,
    showWatermark: Bool,
    pictures: ShareCardPictures
  ) -> CardFrames? {
    guard let drawingData = entry.drawingData, !drawingData.isEmpty else {
      return nil
    }

    // Get paths from cache
    let pathsWithMetadata = DrawingPathCache.shared.getPathsWithMetadata(for: drawingData)
    guard !pathsWithMetadata.isEmpty else { return nil }

    let config = style.animationConfig

    // Calculate actual animation duration based on stroke lengths
    let timingInfo = config.calculateStrokeTiming(for: pathsWithMetadata)
    let actualDuration = timingInfo.totalDuration

    // Calculate frame count based on actual duration
    let frameCount = max(1, Int(ceil(actualDuration * Double(config.frameRate))))

    // Get stroke color resolved for the provided color scheme, or for light mode on a photo. Keyed
    // off the entry's month so a rainbow-theme doodle exports in its month's color.
    let color = Color.appDrawingColor(forMonth: entry.month)
    let picture = pictures[drawingData]
    let strokeColor = if case .replay = picture {
      UIColor(color).onPhoto
    } else {
      resolvedUIColor(for: color, colorScheme: colorScheme)
    }

    let side = CGFloat(style.drawingPixels)

    // Carry the wiggle into the exported video when enabled, so the animated
    // card boils just like the in-app drawing. The dedicated wiggly styles
    // always boil; the user-preference wiggle is gated behind Joodle Pro.
    let isPremium = SubscriptionManager.shared.hasPremiumAccess
    let wiggleOn = style.forcesWiggle || (UserPreferences.shared.enableWigglyStrokes && isPremium)

    return CardFrames(count: frameCount) { i in
      autoreleasepool {
        // Calculate linear progress
        let linearProgress = CGFloat(i) / CGFloat(max(1, frameCount - 1))

        // Apply easeOut curve. Wiggly styles skip the draw-in replay entirely —
        // every frame shows the fully-drawn doodle, only the boil advances.
        let easedProgress = style.forcesWiggle ? 1.0 : DrawingAnimationConfig.applyEaseOut(linearProgress)

        // Advance the boil over real elapsed time (frame index / frame rate) so
        // the wiggle steps at its own ~7fps cadence regardless of export fps.
        let wiggleFrame: Int? = wiggleOn
          ? WigglyStroke.frameIndex(at: Double(i) / Double(config.frameRate))
          : nil

        return self.renderDrawingFrame(
          pathsWithMetadata: pathsWithMetadata,
          progress: easedProgress,
          size: CGSize(width: side, height: side),
          foregroundColor: strokeColor,
          config: config,
          wiggleFrame: wiggleFrame,
          picture: picture
        )
        .map {
          self.renderCardFrame(
            drawingImage: $0,
            entry: entry,
            date: date,
            style: style,
            colorScheme: colorScheme,
            showWatermark: showWatermark
          )
        }
      }
    }
  }

  // Resolve a SwiftUI Color into a UIColor for a specific color scheme (light/dark)
  private func resolvedUIColor(for color: Color, colorScheme: ColorScheme) -> UIColor {
    let uiColor = UIColor(color)
    let style: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
    return uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
  }
}

extension AnimatedDrawingRenderer {
  /// Return the strokes of a video frame as one path.
  static func path(of strokes: [Stroke]) -> CGPath {
    let path = CGMutablePath()
    for stroke in strokes {
      if stroke.isDot {
        path.addDot(at: CGPoint(x: stroke.path.boundingRect.midX, y: stroke.path.boundingRect.midY))
      } else {
        path.addPath(stroke.path.cgPath)
      }
    }
    return path
  }
}
