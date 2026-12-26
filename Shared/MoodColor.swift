//
//  MoodColor.swift
//  Joodle
//

import SwiftUI

extension Mood {
  /// The mood's color, deeper in light mode and lighter in dark mode.
  var color: Color {
    switch self {
    case .awful: RainbowPalette.dynamicColor(light: 0xB0123F, dark: 0xF05E6F)
    case .low: RainbowPalette.dynamicColor(light: 0x6236B0, dark: 0x8770F9)
    case .okay: RainbowPalette.dynamicColor(light: 0x2F86D6, dark: 0x7DBDF7)
    case .good: RainbowPalette.dynamicColor(light: 0x1E9A78, dark: 0x61EBCA)
    case .great: RainbowPalette.dynamicColor(light: 0xD07A00, dark: 0xF7B03F)
    }
  }

  /// Return the mood's color, or gray for a day without a mood.
  static func color(of mood: Mood?) -> Color {
    mood?.color ?? RainbowPalette.dynamicColor(light: 0x84888F, dark: 0xA3A8B0)
  }
}
