import CoreGraphics

/// Dimensions of 35 mm film at 6 units per millimetre. An exposure spans six
/// perforations, which leaves room for a square doodle.
enum FilmGauge {
  static let height: CGFloat = 210
  static let margin: CGFloat = 12
  static let framePitch: CGFloat = 171
  static let doodleSide: CGFloat = 122
  static let maxPhotoSide: CGFloat = 130
  /// Height of the gate, feet included, with room for its shadow.
  static let stage: CGFloat = 278
}

/// The strip's path across the sheet: flat under the gate, then bent down over
/// each side. `scale` is points per film unit.
struct FilmPath: Equatable {
  let scale: CGFloat
  let flatReach: CGFloat
  let bend: CGFloat

  /// The largest path for a sheet this wide whose stage still fits in `height`.
  init(sheetWidth: CGFloat, height: CGFloat = .infinity) {
    let scale = min(1.14, max(0.94, sheetWidth / 352), height / FilmGauge.stage)
    let reach = (sheetWidth / 2 + 3) / scale
    self.scale = scale
    bend = min(84, reach - 98)
    flatReach = reach - bend
  }

  /// Film units from the middle of the gate to the end of the bend.
  var reach: CGFloat { flatReach + bend }

  /// The photo's side in points. It stays inside the gate's 136.8-unit opening
  /// when the keyboard shrinks the film.
  var photoSide: CGFloat {
    min(FilmGauge.maxPhotoSide * scale, max(FilmGauge.doodleSide, (FilmGauge.doodleSide * scale).rounded()))
  }

  /// Distance along the film, from the middle of the gate, that shows at `x` points.
  func distance(at x: CGFloat) -> CGFloat {
    let offset = abs(x) / scale
    let past = min(1, max(0, offset - flatReach) / bend)
    let along = min(offset, flatReach) + bend * asin(past)
    return x < 0 ? -along : along
  }

  /// The frame under a tap at `x` points from the middle of the gate.
  func frame(at x: CGFloat, position: Double) -> Int {
    Int((position + Double(distance(at: x) / FilmGauge.framePitch)).rounded())
  }

  /// If `true`, the film lies under a tap at `y` points from the middle of the gate.
  func covers(y: CGFloat) -> Bool {
    abs(y) <= FilmGauge.height / 2 * scale
  }
}
