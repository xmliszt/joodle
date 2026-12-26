//
//  HeaderButtonsView.swift
//  Joodle
//
//  Created by Li Yuxuan on 12/8/25.
//

import SwiftUI

struct HeaderButtonsView: View {
  let onSettingsAction: () -> Void
  let onShareAction: () -> Void

  var isInMoveMode: Bool = false

  @Namespace private var namespace

  private let spacing: CGFloat = 8

  var body: some View {
    if #available(iOS 26.0, *) {
      GlassEffectContainer(spacing: spacing) {
        HStack(spacing: spacing) {
          if !isInMoveMode {
            MoodViewButton()
              .glassEffectID("moodView", in: namespace)

            Button(action: onSettingsAction) {
              Image(systemName: "gearshape")
            }
            .circularGlassButton()
            .glassEffectID("setting", in: namespace)

            Button(action: onShareAction) {
              Image(systemName: "square.and.arrow.up")
            }
            .circularGlassButton()
            .glassEffectID("share", in: namespace)
          }
        }
      }
      .animation(.springFkingSatifying, value: isInMoveMode)
    } else {
      HStack(spacing: spacing) {
        if !isInMoveMode {
          MoodViewButton()
            .transition(.opacity.combined(with: .scale).animation(.springFkingSatifying))

          Button(action: onSettingsAction) {
            Image(systemName: "gearshape")
          }
          .circularGlassButton()
          .transition(.opacity.combined(with: .scale).animation(.springFkingSatifying))

          Button(action: onShareAction) {
            Image(systemName: "square.and.arrow.up")
          }
          .circularGlassButton()
          .transition(.opacity.combined(with: .scale).animation(.springFkingSatifying))
        }
      }
      .animation(.springFkingSatifying, value: isInMoveMode)
    }
  }
}

#Preview {
  HeaderButtonsView(onSettingsAction: {}, onShareAction: {})
}
