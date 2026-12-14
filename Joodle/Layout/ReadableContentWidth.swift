//
//  ReadableContentWidth.swift
//  Joodle
//

import SwiftUI

extension View {
  /// Cap the view at the spec's `readableContentMaxWidth`, centered in the
  /// space it is offered; where the spec sets none it spans that space.
  func readableContentWidth() -> some View {
    modifier(ReadableContentWidthModifier())
  }
}

private struct ReadableContentWidthModifier: ViewModifier {
  @Environment(\.layoutSpec) private var layoutSpec

  func body(content: Content) -> some View {
    content
      .frame(maxWidth: layoutSpec.readableContentMaxWidth > 0 ? layoutSpec.readableContentMaxWidth : .infinity)
      .frame(maxWidth: .infinity)
  }
}
