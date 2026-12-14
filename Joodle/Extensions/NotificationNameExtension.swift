//
//  Notifications.swift
//  Joodle
//
//  Created by Li Yuxuan on 14/8/25.
//

import Foundation

extension Notification.Name {
  static let deviceDidShake = Notification.Name("deviceDidShake")
  static let didChangeColorScheme = Notification.Name("didChangeColorScheme")
  static let didChangeAccentColor = Notification.Name("didChangeAccentColor")
  static let navigateToDateFromShortcut = Notification.Name("navigateToDateFromShortcut")
  static let openDrawingCanvasFromShortcut = Notification.Name("openDrawingCanvasFromShortcut")
  static let dismissToRootAndNavigate = Notification.Name("dismissToRootAndNavigate")
  static let didChangeAppLanguage = Notification.Name("didChangeAppLanguage")
  static let openShareSheetFromDebug = Notification.Name("openShareSheetFromDebug")
  static let loadReferencePhotoFromDebug = Notification.Name("loadReferencePhotoFromDebug")
  static let openSettingsFromDebug = Notification.Name("openSettingsFromDebug")
  static let openNotePromptFromDebug = Notification.Name("openNotePromptFromDebug")
}
