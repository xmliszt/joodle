//
//  MoodFacePicture.swift
//  Joodle
//

import SwiftUI
import UIKit

@MainActor
extension MoodFace {
  /// Return a still picture of the face in the mood's color, for places that show no custom views.
  static func picture(of mood: Mood, side: CGFloat, colorScheme: ColorScheme) -> UIImage {
    let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
    let color = UIColor(mood.color).resolvedColor(with: traits)
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { renderer in
      draw(mood, in: CGRect(x: 0, y: 0, width: side, height: side), color: color, context: renderer.cgContext)
    }.withRenderingMode(.alwaysOriginal)
  }

  static func draw(_ mood: Mood, in rect: CGRect, color: UIColor, context: CGContext) {
    guard let data = drawingData(for: mood),
          let strokes = try? JSONDecoder().decode([PathData].self, from: data) else { return }
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.minY)
    context.scaleBy(x: rect.width / CANVAS_SIZE, y: rect.height / CANVAS_SIZE)
    context.setStrokeColor(color.cgColor)
    context.setLineWidth(lineWidth(side: rect.width) * CANVAS_SIZE / rect.width)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for stroke in strokes { context.addPath(stroke.makePath().cgPath) }
    context.strokePath()
    context.restoreGState()
  }
}
