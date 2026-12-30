import Foundation
import Testing
@testable import Joodle

struct FilmPathTests {
  @Test(arguments: [328.0, 359, 386, 400])
  func theStripIsFlatUnderTheGateAndReachesPastTheSheet(width: CGFloat) {
    let path = FilmPath(sheetWidth: width)
    #expect(path.flatReach >= 98)
    #expect(path.bend > 0)
    #expect(abs((path.flatReach + path.bend) * path.scale - (width / 2 + 3)) < 0.001)
  }

  @Test func moreFilmShowsPerPointWhereItBendsAway() {
    let path = FilmPath(sheetWidth: 386)
    let flat = path.distance(at: 60) - path.distance(at: 50)
    let bent = path.distance(at: 185) - path.distance(at: 175)
    #expect(abs(flat - 10 / path.scale) < 0.001)
    #expect(bent > 1.5 * flat)
    #expect(path.distance(at: -185) == -path.distance(at: 185))
  }

  @Test func aTapPicksTheFrameUnderIt() {
    let path = FilmPath(sheetWidth: 386)
    #expect(path.frame(at: 0, position: 3) == 3)
    #expect(path.frame(at: 140, position: 3) == 4)
    #expect(path.frame(at: -140, position: 3) == 2)
    #expect(path.frame(at: 40, position: 2.4) == 3)
  }

  @Test func aTapOnTheTableAboveOrBelowMissesTheFilm() {
    let path = FilmPath(sheetWidth: 352)
    #expect(path.covers(y: 104))
    #expect(!path.covers(y: 106))
    #expect(!path.covers(y: -106))
  }

  @Test func aLowStageShrinksTheFilmButStillReachesPastTheSheet() {
    let path = FilmPath(sheetWidth: 360, height: 139)
    #expect(FilmGauge.stage * path.scale == 139)
    #expect(path.reach * path.scale >= 180)
    #expect(path.bend > 0 && path.flatReach > 0)
  }

  @Test(arguments: [328.0, 352, 370, 400])
  func thePhotoFitsThePopupGateWithAndWithoutTheKeyboard(width: CGFloat) {
    let popup = FilmPath(sheetWidth: width, height: FilmGauge.stage * 1.05)
    #expect((122...128).contains(popup.photoSide))
    let typing = FilmPath(sheetWidth: width, height: 110)
    #expect(typing.photoSide < 136.8 * typing.scale)
  }
}
