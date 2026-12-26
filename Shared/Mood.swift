//
//  Mood.swift
//  Joodle
//

/// How a day felt, from worst to best. The raw value is what gets stored and
/// synced, so it must never change.
enum Mood: String, CaseIterable {
  case awful
  case low
  case okay
  case good
  case great
}
