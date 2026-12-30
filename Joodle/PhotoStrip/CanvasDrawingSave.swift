import SwiftData
import SwiftUI

@MainActor
struct CanvasDrawingSave {
  enum Failure: Equatable {
    case dayFull, outOfSpace, other

    init(_ error: Error) {
      self = (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .outOfSpace : .other
    }

    init(rejected slot: DayEntry.DrawingSlot, in context: ModelContext) throws {
      let records = try DayEntry.records(on: slot.date, in: context)
      self = slot.data == nil && records.contains { $0.doodleCount >= DayEntry.maxDoodlesPerDay }
        ? .dayFull : .other
    }
  }

  let slot: DayEntry.DrawingSlot
  let photo: CanvasPhoto?
  let original: CanvasPhoto?
  let encoded: EncodedCanvasPhoto?

  private var usesPhotoStore: Bool { slot.photo != nil || photo != nil }

  func strokes(_ paths: [Path], metadata: [PathMetadata]) -> [PathData] {
    let withPhoto = usesPhotoStore
    return paths.enumerated().map { index, path in
      let dot = index < metadata.count && metadata[index].isDot
      let points = withPhoto ? path.strokePoints(isDot: dot) : path.extractPoints()
      return PathData(points: points, isDot: dot)
    }
  }

  func accepts(_ target: TrialTraceTarget, current: TrialTraceTarget?, premium: Bool, in context: ModelContext) -> Bool {
    premium && target == current && target.matches(slot) && target.isAvailable(in: context)
  }

  func write(
    _ strokes: [PathData]?, via store: any CanvasPhotoStoring, in context: ModelContext,
    trial: TrialTraceTarget? = nil, current: TrialTraceTarget? = nil, premium: Bool = false
  ) throws -> DayEntry.DrawingSlot? {
    if usesPhotoStore {
      if let trial, !accepts(trial, current: current, premium: premium, in: context) { return nil }
      return try store.save(slot, paths: strokes, photo: photo, replacing: original, encoded: encoded)
    }
    guard let strokes else { return nil }
    if let trial, !strokes.isEmpty {
      guard premium else { return nil }
      let bytes = try JSONEncoder().encode(strokes)
      return try trial.save(bytes, slot: slot, current: current, in: context)
    }
    return try slot.save(paths: strokes, photo: slot.photo, in: context.container)
  }
}
