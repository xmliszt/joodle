//
//  Mood.swift
//  Joodle
//

import Foundation

/// How a day felt, from worst to best. The raw value is what gets stored and
/// synced, so it must never change.
enum Mood: String, CaseIterable {
  case awful
  case low
  case okay
  case good
  case great

  /// The name shown and read out, in the app's language.
  var title: LocalizedStringResource {
    switch self {
    case .awful: "Awful"
    case .low: "Low"
    case .okay: "Okay"
    case .good: "Good"
    case .great: "Great"
    }
  }
}
