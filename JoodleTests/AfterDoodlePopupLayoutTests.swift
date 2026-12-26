import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct AfterDoodlePopupLayoutTests {
  @Test(arguments: [
    (LayoutFixture.iPhone17, false, false), (.duoCover, false, false),
    (.duoInnerPortrait, true, false), (.duoInnerLandscape, true, true),
    (.iPadPro11, true, false), (.iPadPro11.landscape, true, true),
  ])
  func doodleSitsBesideTheNoteOnlyWhereItFits(on fixture: LayoutFixture, noteOnly: Bool, withFilm: Bool) {
    let size = fixture.context.size
    #expect(AfterDoodlePopupView.isWide(sceneSize: size, asksMood: false) == noteOnly)
    #expect(AfterDoodlePopupView.isWide(sceneSize: size, asksMood: true) == withFilm)
  }
}
