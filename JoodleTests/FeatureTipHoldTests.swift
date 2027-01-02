//
//  FeatureTipHoldTests.swift
//  JoodleTests
//

import SwiftData
import SwiftUI
import Testing

@testable import Joodle

@MainActor
@Suite(.serialized)
struct FeatureTipHoldTests {
  private static let anchor = FeatureTipDefinitions.AnchorID.multiDoodleCarousel
  private static let frame = CGRect(x: 0, y: 400, width: 300, height: 160)

  private func managerWithDueTip() throws -> FeatureTipManager {
    let suite = "FeatureTipHoldTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let manager = FeatureTipManager(defaults: defaults)
    manager.registerFrame(anchorID: Self.anchor, frame: Self.frame)
    try #require(manager.activeTip?.anchorID == Self.anchor)
    return manager
  }

  @Test func aDueTipShowsAgainAfterTheLastOfTwoHoldsEnds() throws {
    let manager = try managerWithDueTip()
    let (first, second) = (UUID(), UUID())
    manager.hold(by: first)
    #expect(manager.activeTip == nil)
    manager.hold(by: second)
    manager.release(by: first)
    #expect(manager.activeTip == nil)
    manager.release(by: second)
    #expect(manager.activeTip?.anchorID == Self.anchor)
  }

  @Test func aTipThatOneHoldAllowsWaitsForAnotherHold() throws {
    let manager = try managerWithDueTip()
    let popup = UUID()
    manager.hold(by: UUID(), allowing: [Self.anchor])
    #expect(manager.activeTip?.anchorID == Self.anchor)
    manager.hold(by: popup)
    #expect(manager.activeTip == nil)
    manager.release(by: popup)
    #expect(manager.activeTip?.anchorID == Self.anchor)
  }

  enum Popup: CaseIterable { case moodSheet, noteEditor, afterDoodle }

  @Test(arguments: Popup.allCases) func aDueTipWaitsWhileThePopupIsOpen(_ popup: Popup) async throws {
    let container = try ModelContainer(
      for: DayEntry.self, DayMood.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    try await expectTipToWait { PopupHost(popup: popup, state: $0).modelContainer(container) }
  }

  @Test func aDueTipWaitsWhileAScreenHoldsTips() async throws {
    try await expectTipToWait { ConditionHost(state: $0) }
  }

  @Test(arguments: [FeatureTipDefinitions.AnchorID.photoCanvasPan, FeatureTipDefinitions.AnchorID.eraseTool])
  func theCanvasTipFollowsTheCanvasWhileItsControlsStayMounted(_ anchor: String) async throws {
    let manager = try managerWithDueTip()
    let holder = UUID()
    manager.hold(by: holder, allowing: [anchor])
    defer { manager.release(by: holder) }
    let state = PopupState()
    let host = try HostedView(
      CanvasHost(state: state).environment(\.featureTipManager, manager), size: CGSize(width: 402, height: 874))
    defer { host.close() }
    if anchor == FeatureTipDefinitions.AnchorID.photoCanvasPan {
      state.open = true
      try await Task.sleep(for: .milliseconds(200))
      #expect(manager.activeTip?.anchorID != anchor)
    }
    state.zoom = 2
    for open in [true, false, true] {
      state.open = open
      for _ in 0..<50 where (manager.activeTip?.anchorID == anchor) != open {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect((manager.activeTip?.anchorID == anchor) == open)
    }
  }

  @Test func usingTwoFingersBeforeThePhotoCanMoveRetiresTheCanvasTip() throws {
    let manager = try managerWithDueTip()
    let anchor = FeatureTipDefinitions.AnchorID.photoCanvasPan
    manager.hold(by: UUID(), allowing: [anchor])
    manager.markSeen(FeatureTipDefinitions.TipID.photoCanvasPan)
    manager.registerFrame(anchorID: anchor, frame: Self.frame)
    #expect(manager.activeTip == nil)
  }

  @Test func theShareSheetHoldsEveryTipButItsOwn() async throws {
    let container = try ModelContainer(
      for: DayEntry.self, DayMood.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    let manager = try managerWithDueTip()
    let instagram = FeatureTipDefinitions.AnchorID.instagramShare
    manager.registerFrame(anchorID: instagram, frame: Self.frame)
    #expect(manager.activeTip?.anchorID == Self.anchor)

    let host = try HostedView(
      ShareCardSelectorView(year: 2026).modelContainer(container).environment(\.featureTipManager, manager),
      size: CGSize(width: 402, height: 874))
    defer { host.close() }
    for _ in 0..<100 where manager.activeTip?.anchorID == Self.anchor { try await Task.sleep(for: .milliseconds(50)) }
    #expect(manager.activeTip?.anchorID == instagram)
  }

  private func expectTipToWait(under screen: (PopupState) -> some View) async throws {
    let manager = try managerWithDueTip()
    let state = PopupState()
    let host = try HostedView(
      screen(state).environment(\.featureTipManager, manager), size: CGSize(width: 402, height: 874))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(200))
    #expect(manager.activeTip?.anchorID == Self.anchor)

    for open in [true, false] {
      state.open = open
      for _ in 0..<100 where (manager.activeTip == nil) != open { try await Task.sleep(for: .milliseconds(50)) }
      #expect((manager.activeTip == nil) == open)
    }
  }
}

@MainActor
@Observable
private final class PopupState {
  var open = false
  var zoom: CGFloat = 1
}

private struct CanvasHost: View {
  let state: PopupState

  var body: some View {
    SharedCanvasView(
      paths: .constant([]), pathMetadata: .constant([]), currentPath: .constant(Path()),
      currentPathIsDot: .constant(false), isDrawing: .constant(false),
      buttonsConfig: CanvasButtonsConfig(onClear: {}, onToggleEraser: {}),
      backdropImage: UIImage(systemName: "photo"), backdropZoom: state.zoom, showsFeatureTips: state.open,
      onBackdropChange: { _ in }, onCommitStroke: {}
    ) { EmptyView() }
  }
}

private struct ConditionHost: View {
  let state: PopupState

  var body: some View {
    Color.clear.hidesFeatureTips(while: state.open)
  }
}

private struct PopupHost: View {
  let popup: FeatureTipHoldTests.Popup
  let state: PopupState

  private var moodDay: Binding<CalendarDate?> {
    Binding { popup == .moodSheet && state.open ? .today() : nil } set: { _ in }
  }

  var body: some View {
    ZStack {
      if state.open {
        switch popup {
        case .moodSheet:
          EmptyView()
        case .noteEditor:
          NoteEditingPopupView(initialText: "", onSave: { _ in true }, onDismiss: {})
        case .afterDoodle:
          if let prompt = AfterDoodlePrompt(
            day: .today(), isFirstDoodle: true, settings: .init(asksMood: true, asksNote: true),
            hasMood: false, hasNote: false)
          {
            AfterDoodlePopupView(
              prompt: prompt, doodle: nil, onSave: { _, _ in true }, onDismiss: {}, onNavigateToSettings: {})
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .moodSheet(day: moodDay, doodle: nil)
  }
}
