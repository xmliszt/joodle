import SwiftUI
import Testing

@testable import Joodle

struct CanvasToolTests {
  @Test(arguments: [true, false])
  func erasingTheLastLineReturnsToThePenUnlessUndoRestoresInk(emptyAtLift: Bool) {
    var tool = CanvasTool()
    tool.toggle()
    tool.beginTouch()
    tool.canvasEmptied()
    #expect(tool.erasing)
    #expect(tool.touch == .finished)
    tool.endTouch(empty: emptyAtLift)
    #expect(tool.erasing == !emptyAtLift)
    tool.beginTouch()
    #expect(tool.touch == (emptyAtLift ? .draw : .erase))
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
  func switchingToolsDuringAStrokeAffectsOnlyTheNextTouch(erase: Bool) {
    var tool = CanvasTool()
    if erase { tool.toggle() }
    tool.beginTouch()
    tool.toggle()
    #expect(tool.erasing != erase)
    #expect(tool.touch == (erase ? .erase : .draw))
    tool.endTouch(empty: false)
    tool.beginTouch()
    #expect(tool.touch == (erase ? .draw : .erase))
  }

  @Test func undoDuringAPartialEraseStopsTheDragAndKeepsTheEraser() {
    var tool = CanvasTool()
    tool.toggle()
    tool.beginTouch()
    tool.finishErasing()
    #expect(tool.touch == .finished)
    tool.endTouch(empty: false)
    #expect(tool.erasing)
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
    #expect(tool.touch == nil)
    #expect(!tool.erasing)
    tool.toggle()
    #expect(tool.erasing)
  }
}
