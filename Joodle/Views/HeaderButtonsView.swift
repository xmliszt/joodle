//
//  HeaderButtonsView.swift
//  Joodle
//
//  Created by Li Yuxuan on 12/8/25.
//

import SwiftUI

struct HeaderButtonsView: View {
  @Environment(\.layoutContext) private var layoutContext
  // External bindings for integration with HeaderView
  let viewMode: ViewMode
  let onToggleViewMode: () -> Void
  let onSettingsAction: () -> Void
  let onShareAction: () -> Void

  /// When true, hides the view mode toggle button (move drawing mode)
  var isInMoveMode: Bool = false
  /// When true, adds tutorial highlight anchors to interactive elements
  var tutorialMode: Bool = false

  @Namespace private var namespace

  private let spacing: CGFloat = 8

  /// Settings shares the header with the toggle only in year mode; without a
  /// year mode it always shows.
  private var showsSettings: Bool {
    !isInMoveMode && (viewMode == .year || !layoutContext.supportsYearMode)
  }

  var body: some View {
    if #available(iOS 26.0, *) {
      GlassEffectContainer(spacing: spacing) {
        HStack(spacing: spacing) {
          // Settings Button (Left) - only visible when in year mode
          if showsSettings {
            Button(action: onSettingsAction) {
              Image(systemName: "gearshape")
            }
            .circularGlassButton()
            .glassEffectID("setting", in: namespace)
          }

          if !isInMoveMode {
            Button(action: onShareAction) {
              Image(systemName: "square.and.arrow.up")
            }
            .circularGlassButton()
            .glassEffectID("share", in: namespace)
          }

          // Main Toggle Button (Right) - hidden in move mode
          if !isInMoveMode && layoutContext.supportsYearMode {
            Button(action: onToggleViewMode) {
              Image(systemName: viewMode == .now ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .circularGlassButton()
            .glassEffectID("view-mode", in: namespace)
            .applyIf(tutorialMode) { view in
              view.tutorialHighlightAnchor(.viewModeButton, cornerRadius: 22)
            }
          }
        }
      }
      .animation(.springFkingSatifying, value: viewMode)
      .animation(.springFkingSatifying, value: isInMoveMode)
    } else {
      HStack(spacing: spacing) {
        // Settings Button (Left) - only visible when in year mode
        if showsSettings {
          Button(action: onSettingsAction) {
            Image(systemName: "gearshape")
          }
          .circularGlassButton()
          .transition(.opacity.combined(with: .scale).animation(.springFkingSatifying))
        }

        if !isInMoveMode {
          Button(action: onShareAction) {
            Image(systemName: "square.and.arrow.up")
          }
          .circularGlassButton()
          .transition(.opacity.combined(with: .scale).animation(.springFkingSatifying))
        }

        // Main Toggle Button (Right) - hidden in move mode
        if !isInMoveMode && layoutContext.supportsYearMode {
          Button(action: onToggleViewMode) {
            Image(systemName: viewMode == .now ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
          }
          .circularGlassButton()
          .applyIf(tutorialMode) { view in
            view.tutorialHighlightAnchor(.viewModeButton, cornerRadius: 22)
          }
        }
      }
      .animation(.springFkingSatifying, value: viewMode)
      .animation(.springFkingSatifying, value: isInMoveMode)
    }

  }
}

#Preview {
  @Previewable @State var viewMode: ViewMode = .now

  VStack(spacing: 20) {
    HeaderButtonsView(
      viewMode: viewMode,
      onToggleViewMode: {
        viewMode = viewMode == .now ? .year : .now
      },
      onSettingsAction: {
        print("Settings tapped")
      },
      onShareAction: {}
    )

    Button("Toggle Mode") {
      viewMode = viewMode == .now ? .year : .now
    }
  }
  .padding()
}

#Preview("Tutorial Mode") {
  @Previewable @State var viewMode: ViewMode = .now

  VStack(spacing: 20) {
    HeaderButtonsView(
      viewMode: viewMode,
      onToggleViewMode: {
        viewMode = viewMode == .now ? .year : .now
      },
      onSettingsAction: {
        print("Settings tapped")
      },
      onShareAction: {},
      tutorialMode: true
    )

    Button("Toggle Mode") {
      viewMode = viewMode == .now ? .year : .now
    }
  }
  .padding()
}
