import SwiftUI

/// One day's mood as the film picker shows it. Raw values match the saved mood.
enum FilmMood: String, CaseIterable {
  case awful, low, okay, good, great

  /// Every exposure on the strip in order. The first is the clear No mood frame.
  static let frames: [FilmMood?] = [nil] + allCases

  static func frame(of mood: FilmMood?) -> Int {
    frames.firstIndex(of: mood) ?? 0
  }

  var title: LocalizedStringResource {
    switch self {
    case .awful: "Awful"
    case .low: "Low"
    case .okay: "Okay"
    case .good: "Good"
    case .great: "Great"
    }
  }

  static func title(of mood: FilmMood?) -> LocalizedStringResource {
    mood?.title ?? "No mood"
  }

  private var tones: (light: UInt32, dark: UInt32) {
    switch self {
    case .awful: (0xB0123F, 0xF05E6F)
    case .low: (0x6236B0, 0x8770F9)
    case .okay: (0x2F86D6, 0x7DBDF7)
    case .good: (0x1E9A78, 0x61EBCA)
    case .great: (0xD07A00, 0xF7B03F)
    }
  }

  func ink(in scheme: ColorScheme) -> Color {
    Self.color(scheme == .dark ? tones.dark : tones.light)
  }

  static func ink(of mood: FilmMood?, in scheme: ColorScheme) -> Color {
    mood?.ink(in: scheme) ?? color(scheme == .dark ? 0xA3A8B0 : 0x84888F)
  }

  private static func color(_ hex: UInt32) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
          blue: Double(hex & 0xFF) / 255)
  }
}
