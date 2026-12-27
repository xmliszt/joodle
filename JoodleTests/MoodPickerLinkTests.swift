//
//  MoodPickerLinkTests.swift
//  JoodleTests
//

import SwiftData
import SwiftUI
import Testing

@testable import Joodle

@MainActor
@Suite(.serialized)
struct MoodPickerLinkTests {
  @Test(arguments: [
    ("joodle://today/mood", true), ("joodle://today", false), ("joodle://today/xyz", false),
  ]) func onlyTheMoodPathOfALinkToTodayAsksForTheMoodPicker(link: String, opensMoodPicker: Bool) throws {
    let request = CalendarNavigation.today(link: try #require(URL(string: link)))
    #expect(request.opensMoodPicker == opensMoodPicker)
    #expect(CalendarDate.from(request.date) == .today())
  }

  @Test(arguments: [("joodle://today", false), ("joodle://today/mood", true)])
  func onlyTheRequestForTheMoodPickerWaitsForAnOpenNote(link: String, waits: Bool) throws {
    var request = CalendarNavigation.today(link: try #require(URL(string: link)))
    request.didDismiss(for: request.id)
    #expect((request.destination(canvasOpen: false, noteOpen: true) == nil) == waits)
    #expect(request.destination(canvasOpen: false, noteOpen: false) == request)
  }

  @Test func theLinkOpensMoodViewAndTheMoodPicker() async throws {
    let calendar = try await LinkedCalendarHost(link: "joodle://today/mood")
    defer { calendar.close() }
    try await calendar.waitForPicker()
    #expect(calendar.showsPicker)
    #expect(calendar.preferences.showsMoodView)
  }

  @Test func theLinkToTodayKeepsDoodleViewAndOpensNoMoodPicker() async throws {
    let calendar = try await LinkedCalendarHost(link: "joodle://today")
    defer { calendar.close() }
    try await Task.sleep(for: .seconds(1.5))
    #expect(!calendar.showsPicker)
    #expect(!calendar.preferences.showsMoodView)
  }

  @Test func theMoodPickerWaitsUntilWhatsNewCloses() async throws {
    let modals = LaunchModalCoordinator.shared
    try #require(modals.take(.changelog))
    defer { modals.release(.changelog) }
    let calendar = try await LinkedCalendarHost(link: "joodle://today/mood")
    defer { calendar.close() }
    try await Task.sleep(for: .seconds(1.5))
    #expect(!calendar.showsPicker)
    modals.release(.changelog)
    try await calendar.waitForPicker()
    #expect(calendar.showsPicker)
  }

  @Test(arguments: [true, false])
  func aWaitingMoodPickerIsGivenUpWhenTheAppIsLeftOrAnotherLinkArrives(leavesApp: Bool) async throws {
    let modals = LaunchModalCoordinator.shared
    try #require(modals.take(.changelog))
    defer { modals.release(.changelog) }
    let calendar = try await LinkedCalendarHost(link: "joodle://today/mood")
    defer { calendar.close() }
    if leavesApp { try await calendar.leaveAndReturn() } else { try await calendar.open("joodle://today") }
    modals.release(.changelog)
    try await Task.sleep(for: .seconds(1.5))
    #expect(!calendar.showsPicker)
  }
}

/// The calendar on screen after it has handled a link.
@MainActor
private final class LinkedCalendarHost {
  let preferences: UserPreferences
  private let tips: FeatureTipManager
  private let state = LinkState()
  private let host: HostedView

  /// The mood picker holds the feature tips back, and nothing else that these tests open does.
  var showsPicker: Bool { tips.activeTip == nil }

  init(link: String) async throws {
    let defaults = try #require(UserDefaults(suiteName: "MoodPickerLinkTests-\(UUID())"))
    preferences = UserPreferences(defaults: defaults)
    tips = FeatureTipManager(defaults: defaults)
    tips.registerFrame(anchorID: FeatureTipDefinitions.AnchorID.moodView, frame: CGRect(x: 0, y: 0, width: 44, height: 44))
    let container = try ModelContainer(
      for: DayEntry.self, DayMood.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    host = try HostedView(
      LinkedCalendar(state: state)
        .modelContainer(container)
        .environment(\.userPreferences, preferences)
        .environment(\.featureTipManager, tips),
      size: CGSize(width: 402, height: 874))
    try await open(link)
  }

  func open(_ link: String) async throws {
    var request = CalendarNavigation.today(link: try #require(URL(string: link)))
    request.didDismiss(for: request.id)
    state.request = request
    for _ in 0..<200 where state.request != nil { try await Task.sleep(for: .milliseconds(50)) }
    try #require(state.request == nil)
  }

  func leaveAndReturn() async throws {
    for phase in [ScenePhase.background, .active] {
      state.scenePhase = phase
      try await Task.sleep(for: .milliseconds(200))
    }
  }

  func waitForPicker() async throws {
    for _ in 0..<200 where !showsPicker { try await Task.sleep(for: .milliseconds(50)) }
  }

  func close() { host.close() }
}

@MainActor
@Observable
private final class LinkState {
  var request: CalendarNavigation?
  var scenePhase = ScenePhase.active
}

private struct LinkedCalendar: View {
  @Bindable var state: LinkState

  var body: some View {
    NavigationStack { ContentView(calendarNavigation: $state.request) }
      .environment(\.scenePhase, state.scenePhase)
  }
}
