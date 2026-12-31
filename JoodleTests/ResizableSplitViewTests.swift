import SwiftUI
import Testing

@testable import Joodle

@MainActor
@Suite(.serialized)
struct ResizableSplitViewTests {
  private final class Reported {
    var panel: CGRect?
    var shownHeight: CGFloat = 0
  }

  /// Return the frame that the split reports for its open entry panel.
  private func entryPanel(on device: LayoutFixture) async throws -> CGRect? {
    let reported = Reported()
    let host = try HostedView(
      ResizableSplitView(
        top: { Color.white },
        bottom: { Color.white.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { reported.shownHeight = $0 } },
        hasBottomView: true
      )
        .coordinateSpace(name: LayoutSceneSpace.name)
        .onPreferenceChange(SplitEntryPanelFramePreferenceKey.self) { reported.panel = $0 }
        .environment(\.layoutContext, device.context)
        .environment(\.layoutSpec, .resolve(device.context)),
      size: device.size)
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(800))
    try #require(reported.shownHeight > 100, "The entry panel is not open")
    return reported.panel
  }

  @Test func aSideBySideSplitReportsItsEntryPanel() async throws {
    #expect(try await entryPanel(on: .iPadPro11.landscape) != nil)
  }

  @Test func aStackedSplitReportsNoEntryPanel() async throws {
    #expect(try await entryPanel(on: .iPhone17) == nil, "It would change with every frame of a pull")
  }
}
