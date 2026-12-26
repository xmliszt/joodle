//
//  MoodOrb.swift
//  Joodle
//

import SwiftUI

/// A glass ball with the mushroom on its front and the smiley on its back.
struct MoodOrb: View {
  /// The size of the glass buttons beside it, which are smaller before iOS 26.
  static var side: CGFloat {
    if #available(iOS 26, *) { 44 } else { 40 }
  }

  struct Look {
    let dark: Bool
    let moreContrast: Bool
    /// If `true`, the icon on the far side does not show through the ball.
    let opaque: Bool
  }

  /// 0 shows the doodle side, 1 the mood side.
  let position: Double
  let look: Look

  var body: some View {
    HStack(spacing: 0) {
      OrbIcon(icon: OrbIcon.mushroom, side: 24)
        .frame(width: Self.side, height: Self.side)
      OrbIcon(icon: OrbIcon.smiley, side: 24)
        .frame(width: Self.side, height: Self.side)
    }
    .foregroundStyle(look.dark ? .white : .black)
    .layerEffect(
      ShaderLibrary.moodOrb(
        .float(Self.side), .float(position * .pi), .float(look.dark ? 1 : 0),
        .float(look.moreContrast ? 1 : 0), .float(look.opaque ? 0 : 1)),
      maxSampleOffset: CGSize(width: Self.side * 2, height: Self.side))
    .frame(width: Self.side, height: Self.side, alignment: .leading)
    .clipShape(Circle())
    .overlay { if look.moreContrast { Circle().strokeBorder(look.dark ? .white : .black) } }
    .environment(\.colorScheme, look.dark ? .dark : .light)
    .accessibilityHidden(true)
  }

  /// Return the ball as a picture, for the Duo's sensor bar, which shows no custom views.
  @MainActor
  func picture(scale: CGFloat) -> UIImage? {
    let renderer = ImageRenderer(content: self)
    renderer.scale = scale
    return renderer.uiImage?.withRenderingMode(.alwaysOriginal)
  }
}
