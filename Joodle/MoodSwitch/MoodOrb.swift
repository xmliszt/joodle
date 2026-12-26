//
//  MoodOrb.swift
//  Joodle
//

import SwiftUI

/// The mushroom and the smiley on the two sides of a ball. At rest it draws only
/// the icon in front, for the glass of the button around it.
struct MoodOrb: View {
  @Environment(\.colorScheme) private var colorScheme

  /// The size of the glass buttons beside it, which are smaller before iOS 26.
  static var side: CGFloat {
    if #available(iOS 26, *) { 44 } else { 40 }
  }

  /// An even number shows the doodle side, an odd one the mood side.
  let position: Double
  var iconSide: CGFloat = 24
  /// As wide as the lines of the icons beside the ball.
  var lineWidth: CGFloat = 1.37
  /// How dark the ball's edge gets in the middle of a turn, from 0 to 1.
  var shading = 0.16

  var body: some View {
    HStack(spacing: 0) {
      OrbIcon(icon: OrbIcon.mushroom, side: iconSide, lineWidth: lineWidth)
        .frame(width: Self.side, height: Self.side)
      OrbIcon(icon: OrbIcon.smiley, side: iconSide, lineWidth: lineWidth)
        .frame(width: Self.side, height: Self.side)
    }
    // The system glass draws no shader over `.primary`.
    .foregroundStyle(colorScheme == .dark ? .white : .black)
    .layerEffect(
      ShaderLibrary.moodOrb(.float(Self.side), .float(position * .pi), .float(shading)),
      maxSampleOffset: CGSize(width: Self.side * 2, height: Self.side))
    .frame(width: Self.side, height: Self.side, alignment: .leading)
    .clipped()
    .accessibilityHidden(true)
  }

  /// Return the icon as a picture, for the Duo's sensor bar, which shows no custom
  /// views. The bar adds the glass and the color, and its icons are larger than elsewhere.
  @MainActor
  static func picture(at position: Double, scale: CGFloat) -> UIImage? {
    let renderer = ImageRenderer(content: MoodOrb(position: position, iconSide: 28, lineWidth: 1.95, shading: 0))
    renderer.scale = scale
    return renderer.uiImage?.withRenderingMode(.alwaysTemplate)
  }
}
