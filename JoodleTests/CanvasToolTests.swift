import SwiftUI
import Testing

@testable import Joodle

struct CanvasToolTests {
  @Test(arguments: [true, false])
  func erasingTheLastLineStopsTheDragEvenIfUndoRestoresInk(emptyAtLift: Bool) {
    var tool = CanvasTool()
    tool.toggle()
    tool.beginTouch()
    tool.canvasEmptied()
    #expect(tool.erasing)
    #expect(tool.touch == .finished)
    tool.endTouch(empty: emptyAtLift)
    #expect(!tool.erasing)
    tool.beginTouch()
    #expect(tool.touch == .draw)
  }

  @Test func undoingTheLastLineDuringAPenStrokeKeepsDrawing() {
    var tool = CanvasTool()
    tool.beginTouch()
    tool.canvasEmptied()
    #expect(tool.touch == .draw)
  }

  @Test func emptyingAnIdleCanvasReturnsToThePen() {
    var tool = CanvasTool()
    tool.toggle()
    tool.canvasEmptied()
    #expect(!tool.erasing)
  }

  @Test(arguments: [true, false])
  func aSecondFingerCannotSwitchToolsDuringAStroke(erase: Bool) {
    var tool = CanvasTool()
    if erase { tool.toggle() }
    tool.beginTouch()
    #expect(tool.touch == (erase ? .erase : .draw))
    let toggled = tool.toggle()
    #expect(!toggled)
    #expect(tool.erasing == erase)
    tool.endTouch(empty: false)
    #expect(tool.erasing == erase)
    let accepted = tool.toggle()
    #expect(accepted)
    #expect(tool.erasing != erase)
  }

  @Test func undoDuringAPartialEraseStopsTheRestOfTheDrag() {
    var tool = CanvasTool()
    tool.toggle()
    tool.beginTouch()
    tool.finishErasing()
    #expect(tool.touch == .finished)
  }

  @MainActor @Test func anInterruptedEraseReleasesTheToolWithoutCommittingInk() {
    var tool = CanvasTool()
    tool.toggle()
    tool.beginTouch()
    finishInterruptedStroke(drawing: .constant(false), path: .constant(Path()), endTouch: {
      tool.endTouch(empty: true)
    }) {
      Issue.record("An erase committed a stroke")
    }
    #expect(!tool.erasing)
    tool.toggle()
    #expect(tool.erasing)
  }
}
