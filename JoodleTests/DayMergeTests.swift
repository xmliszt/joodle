import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor
struct DayMergeTests {
  private let fixture = DoodlePhotoTests()

  @Test func overflowShowsTheRowWithANoteAndKeepsBothRows() throws {
    let context = ModelContext(try fixture.store())
    let day = fixture.day
    let full = DayEntry(body: "", calendarDate: day, drawingData: Data([2]))
    full.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    context.insert(full)
    try context.save()
    let slot = DayEntry.DrawingSlot(date: day, entry: full, index: 2)
    let incoming = DayEntry(body: "Note", calendarDate: day, drawingData: Data([1]))
    context.insert(incoming)
    try context.save()
    _ = try slot.save(Data([4]), in: context)
    let rows = [incoming, full]
    #expect(!DayEntry.mergeSelectedDuplicates(rows, in: context))
    #expect(DayEntry.preferredEntry(for: day.displayDate, in: rows) === incoming)
    #expect(DayEntry.entriesByDate(rows)[day.dateString] === incoming)
    #expect(full.doodleCount == 3)
    #expect(try DayEntry.records(on: day, in: context).count == 2)
  }

  @Test func onlySyncedContentCanBreakATie() throws {
    let context = ModelContext(try fixture.store())
    let a = DayEntry(body: "A", calendarDate: fixture.day, drawingData: Data([1]))
    let b = DayEntry(body: "A", calendarDate: fixture.day, drawingData: Data([1]))
    b.createdAt = a.createdAt
    context.insert(a)
    context.insert(b)
    let extra = Doodle(drawingData: Data([2]))
    a.setDoodles(a.doodles + [extra])
    b.setDoodles(b.doodles + [Doodle(id: extra.id, drawingData: Data([2]), thumbnail20: Data([1]))])
    try context.save()
    #expect(!DayEntry.mergeSelectedDuplicates([b, a], in: context))
    #expect(try DayEntry.records(on: fixture.day, in: context).count == 2)
    let slots = [a, b].map { DayEntry.DrawingSlot(date: fixture.day, entry: $0, index: 0) }
    #expect(try slots.allSatisfy { try $0.moveSource(in: context) != nil })
    let next: CalendarDate = "2026-12-23"
    for slot in slots {
      #expect(throws: DayEntry.DrawingSlot.PhotoError.staleDrawing) { try slot.move(to: next, in: context) }
    }
    #expect(try DayEntry.records(on: next, in: context).isEmpty)
    #expect([a, b].allSatisfy { $0.doodleCount == 2 })
    let third = DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([3]))
    #expect(!DayEntry.canMerge([third, a, b]))
    b.body = "B"
    #expect(try slots[0].moveSource(in: context, requireUnique: true) === a)
    #expect(try slots[1].moveSource(in: context) == nil)
    b.body = ""
    #expect(DayEntry.prefers(a, b))
    b.body = "A"
    b.updateDoodle(at: 1, drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    #expect(DayEntry.prefers(a, b))
    let other = Doodle(drawingData: extra.drawingData)
    b.setDoodles([b.doodles[0], other])
    #expect(DayEntry.prefers(a, b) != DayEntry.prefers(b, a))
    #expect(!DayEntry.canMerge([a, b]))
    a.body = ""
    b.body = ""
    a.removeDoodle(at: 1)
    third.createdAt = a.createdAt
    #expect(!DayEntry.canMerge([a, b, third]))
    #expect(DayEntry.canMerge([a, third]))
    DayEntry.mergeDoodles(from: third, into: a)
    #expect(!DayEntry.canMerge([a, b]))
    b.createdAt.addTimeInterval(1)
    #expect(DayEntry.canMerge([a, b]))
  }

  @Test(arguments: [2, 3])
  func exchangingDeletionsLeavesTheSameDayInBothStores(count: Int) throws {
    let day = fixture.day
    let links = [fixture.kept, PhotoLink(role: .kept)]
    let photos = try links.map { try fixture.drawing($0) }.sorted { $0.lexicographicallyPrecedes($1) }
    let jpeg = try DoodlePhotoJPEG(square: fixture.square(12)).data
    let drawings = count == 2 ? [Data([1]), Data([2])] : [Data([1])] + photos
    let notes = ["Sun", "Sky", "Sun"]
    let stores = try [fixture.store(), fixture.store()]
    var replicas: [(ids: [PersistentIdentifier], survivor: Int)] = []
    for (device, store) in stores.enumerated() {
      let context = store.mainContext
      let rows = drawings.map { _ in DayEntry(body: "", calendarDate: day) }
      for row in rows { context.insert(row) }
      try context.save()
      // Assign the same logical records opposite local IDs, even if SwiftData reorders inserts.
      let local = rows.sorted { $0.persistentModelID < $1.persistentModelID }
      let ordered = device == 0 ? local : Array(local.reversed())
      let ids = ordered.map(\.persistentModelID)
      for (index, row) in ordered.enumerated() {
        row.createdAt = try #require(DayEntry.stringToDate(day.dateString))
        row.drawingData = drawings[index]
        row.body = notes[index]
        if count == 3 {
          row.createdAt.addTimeInterval(Double(index))
          row.drawingThumbnail20 = Data([UInt8(device)])
          row.drawingThumbnail200 = row === local.first ? jpeg : nil
        }
      }
      for link in links where count == 3 {
        context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
      }
      try context.save()
      if device == 0 {
        #expect(DayEntry.mergeSelectedDuplicates(local, in: context))
      } else {
        let result = DuplicateEntryCleanup.shared.forceCleanupDuplicates(modelContext: context)
        #expect(result.deleted == count - 1)
        #expect(result.merged == count - 1)
      }
      let saved = try DayEntry.records(on: day, in: ModelContext(store))
      let survivor = try #require(saved.first)
      replicas.append((ids, try #require(ids.firstIndex(of: survivor.persistentModelID))))
    }

    var merged: [DayEntry] = []
    for (device, store) in stores.enumerated() {
      let context = ModelContext(store)
      let keptByPeer = replicas[device].ids[replicas[1 - device].survivor]
      for row in try DayEntry.records(on: day, in: context) where row.persistentModelID != keptByPeer {
        context.delete(row)
      }
      try context.save()
      let saved = try DayEntry.records(on: day, in: context)
      try #require(saved.count == 1)
      let row = try #require(saved.first)
      #expect(row.createdAt == DayEntry.stringToDate(day.dateString))
      #expect(row.drawingBytes == drawings)
      #expect(row.body == "Sun\n\n---\n\nSky")
      #expect(Set(row.doodles.map(\.id)).count == count)
      let encoder = JSONEncoder()
      encoder.outputFormatting = .sortedKeys
      #expect(try encoder.encode(Array(row.doodles.dropFirst())) == row.extraDoodlesData)
      if count == 3 { #expect(row.drawingThumbnail20 == Data([UInt8(device)])) }
      for bytes in row.drawingBytes.dropFirst() where count == 3 {
        #expect(try DoodlePhoto.resolve(bytes, in: context)?.imageData == jpeg)
      }
      merged.append(row)
    }
    #expect(merged[0].doodles.map(\.id) == merged[1].doodles.map(\.id))
    #expect(merged[0].extraDoodlesData == merged[1].extraDoodlesData)
  }

  @Test func anOpenNoteStaysOnItsRowAndReplayingAnImportDoesNotRepeatIt() throws {
    let context = ModelContext(try fixture.store())
    let day = fixture.day
    let local = DayEntry(body: "Draft", calendarDate: day, drawingData: Data([2]))
    context.insert(local)
    try context.save()
    let draft = DayEntry.NoteDraft(date: day.displayDate, entry: local, initialText: local.body)
    let incoming = DayEntry(body: "Sunset", calendarDate: day, drawingData: Data([1]))
    incoming.appendDoodle(drawingData: Data([3]), thumbnail20: Data([1]), thumbnail200: nil)
    context.insert(incoming)
    try context.save()
    let rows = [local, incoming]
    #expect(DayEntry.duplicatesToMerge(rows, editing: true).isEmpty)
    #expect(try draft.save("Sun", in: context))
    #expect(local.body == "Sun")
    #expect(DayEntry.mergeSelectedDuplicates(rows, in: context))
    #expect(incoming.body == "Sunset\n\n---\n\nSun")
    #expect(incoming.doodles[1].thumbnail20 == nil)
    let blob = incoming.extraDoodlesData
    let replay = DayEntry(body: "Sun", calendarDate: day, drawingData: Data([2]))
    let empty = DayEntry(body: "", calendarDate: day)
    context.insert(replay)
    context.insert(empty)
    #expect(DayEntry.mergeSelectedDuplicates([empty, replay, incoming], in: context))
    #expect(incoming.body == "Sunset\n\n---\n\nSun")
    #expect(incoming.extraDoodlesData == blob)
    let overlap = DayEntry(body: "Sun\n\n---\n\nSky", calendarDate: day)
    context.insert(overlap)
    #expect(DayEntry.mergeSelectedDuplicates([incoming, overlap], in: context))
    #expect(incoming.body == "Sunset\n\n---\n\nSun\n\n---\n\nSky")
  }

  @Test func aCompactedCarouselDoesNotReuseAnExistingID() throws {
    let target = DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([1]))
    #expect(DayEntry.canMerge([target]))
    for byte: UInt8 in [2, 3, 4] {
      let source = DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([byte]))
      #expect(DayEntry.mergeDoodles(from: source, into: target))
      if byte == 3 { target.removeDoodle(at: 1) }
    }
    let extras = try JSONDecoder().decode([Doodle].self, from: #require(target.extraDoodlesData))
    #expect(extras.map(\.id) == target.doodles.dropFirst().map(\.id))
    #expect(Set(target.doodles.map(\.id)).count == 3)
  }

  @Test func launchCountsOnlyRowsThatContributeContent() throws {
    let context = ModelContext(try fixture.store())
    for note in ["Sky", "Sky", ""] {
      context.insert(DayEntry(body: note, calendarDate: fixture.day))
    }
    context.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([1])))
    context.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([2])))
    try context.save()
    let result = DuplicateEntryCleanup.shared.forceCleanupDuplicates(modelContext: context)
    #expect(result.merged == 2)
    #expect(result.deleted == 4)
    #expect(try DayEntry.records(on: fixture.day, in: context).map(\.body) == ["Sky"])
  }

  @Test(arguments: [true, false])
  func aDrawingWithAPhotoUsesTheSameSlotEvenWhenTheDayIsFull(linkedFirst: Bool) throws {
    let plain = Data(#"[{"points":[[0,0],[31,16]],"isDot":false}]"#.utf8)
    let linked = try fixture.drawing(fixture.kept)
    let target = DayEntry(body: "First", calendarDate: fixture.day, drawingData: Data([1]))
    let source = DayEntry(body: "", calendarDate: fixture.day, drawingData: linkedFirst ? plain : linked)
    target.appendDoodle(drawingData: linkedFirst ? linked : plain, thumbnail20: nil, thumbnail200: nil)
    let id = target.doodles[1].id
    #expect(DayEntry.canMerge([source, target], reserving: 1))
    target.appendDoodle(drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    #expect(!DayEntry.canMerge([target], reserving: 1))
    #expect(DayEntry.canMerge([target, source]))
    #expect(DayEntry.mergeDoodles(from: source, into: target) == !linkedFirst)
    #expect(target.drawingBytes == [Data([1]), linked, Data([2])])
    #expect(target.doodles[1].id == id)
    source.drawingData = try fixture.drawing(PhotoLink(role: .traced))
    #expect(!DayEntry.canMerge([target, source]))
    #expect(!DayEntry.mergeDoodles(from: source, into: target))
  }

  @Test func onlyLinkedCopiesCompareLinesInsteadOfBytes() throws {
    let linked = try fixture.drawing(fixture.kept)
    let plain = Data(#"[{"points":[[0,0],[31,16]],"isDot":false}]"#.utf8)
    let escaped = Data(#"[{"isDot":false,"\u0070oints":[[0,0],[31,16]]}]"#.utf8)
    let changed = try fixture.drawing(fixture.kept, lines: [fixture.line, fixture.line])
    let reordered = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: linked),
                                                options: [.sortedKeys, .prettyPrinted])
    for (first, second) in [(plain, escaped), (linked, changed), (plain, changed), (Data([0]), linked)] {
      let target = DayEntry(body: "", calendarDate: fixture.day, drawingData: first)
      let source = DayEntry(body: "", calendarDate: fixture.day, drawingData: second)
      #expect(DayEntry.mergeDoodles(from: source, into: target))
      #expect(target.drawingBytes == [first, second])
    }
    let target = DayEntry(body: "", calendarDate: fixture.day, drawingData: linked)
    let source = DayEntry(body: "", calendarDate: fixture.day, drawingData: reordered)
    #expect(!DayEntry.mergeDoodles(from: source, into: target))
    #expect(target.drawingBytes == [linked])
  }

  @Test func aReorderedLinkLeavesThePlainSlotForADifferentPhoto() throws {
    let first = try fixture.drawing(fixture.kept)
    var other = fixture.kept
    other.photoID = UUID()
    let second = try fixture.drawing(other)
    let reordered = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: first),
                                                options: [.sortedKeys, .prettyPrinted])
    let target = DayEntry(body: "First", calendarDate: fixture.day, drawingData: try JSONEncoder().encode([fixture.line]))
    target.appendDoodle(drawingData: first, thumbnail20: nil, thumbnail200: nil)
    target.appendDoodle(drawingData: Data([1]), thumbnail20: nil, thumbnail200: nil)
    let source = DayEntry(body: "", calendarDate: fixture.day, drawingData: reordered)
    source.appendDoodle(drawingData: second, thumbnail20: nil, thumbnail200: nil)
    #expect(DayEntry.canMerge([target, source]))
    #expect(DayEntry.mergeDoodles(from: source, into: target))
    #expect(target.drawingBytes == [second, first, Data([1])])
    let plain = try JSONEncoder().encode([fixture.line])
    target.setDoodles([Doodle(drawingData: plain), Doodle(drawingData: plain)])
    #expect(DayEntry.mergeDoodles(from: source, into: target))
    #expect(target.drawingBytes == [reordered, second])
  }

  @Test func aLateDrawingCannotDeleteAnEarlierWinnerAfterAPhotoIsRestored() throws {
    func plain(_ x: Int) -> DayEntry {
      let bytes = Data(#"[{"isDot":false,"points":[[0,0],[\#(x),16]]}]"#.utf8)
      return DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes)
    }
    let a = plain(31)
    let b = plain(32)
    let other = plain(33)
    let link = PhotoLink(version: 2, role: .traced)
    let photo = String(decoding: try JSONEncoder().encode(link), as: UTF8.self)
    let linked = Data(#"[{"photo":\#(photo),"isDot":false,"points":[[0,0],[31,16]]}]"#.utf8)
    let c = DayEntry(body: "", calendarDate: fixture.day, drawingData: linked)
    b.createdAt = a.createdAt
    other.createdAt = a.createdAt
    c.createdAt = a.createdAt.addingTimeInterval(1)
    #expect(DayEntry.canMerge([a, b, c]) && DayEntry.prefers(a, b))
    #expect(DayEntry.canMerge([a, c]))
    #expect(DayEntry.mergeDoodles(from: c, into: a))
    #expect(DayEntry.prefers(b, a) && !DayEntry.canMerge([a, b]))
    #expect(!DayEntry.canMerge([a, b, other]))
    b.drawingData = Data([255])
    #expect(DayEntry.prefers(a, b) && !DayEntry.canMerge([a, b]))
    b.drawingData = nil
    b.body = "Note"
    #expect(DayEntry.canMerge([a, b]))
  }

  @Test func differentNotesWithTheSameScoreAndTimeStayOnTheirOwnRows() throws {
    let context = ModelContext(try fixture.store())
    let noon = try #require(DayEntry.stringToDate(fixture.day.dateString))
    for note in ["Hi", "Yo"] {
      let row = DayEntry(body: note, calendarDate: fixture.day)
      row.createdAt = noon
      context.insert(row)
    }
    try context.save()
    let rows = try DayEntry.records(on: fixture.day, in: context)
    #expect(!DayEntry.mergeSelectedDuplicates(rows, in: context))
    #expect(try DayEntry.records(on: fixture.day, in: context).map(\.body).sorted() == ["Hi", "Yo"])
  }

  @Test(arguments: [true, false], [true, false])
  func equalScoreNoonNotesKeepACommonRowAfterALateImport(photo: Bool, reversed: Bool) throws {
    let noon = try #require(DayEntry.stringToDate(fixture.day.dateString))
    let link = String(decoding: try JSONEncoder().encode(fixture.kept), as: UTF8.self)
    func ink(_ x: Int, linked: Bool = false) -> Data {
      let field = linked ? #""photo":\#(link),"# : ""
      return Data(#"[{\#(field)"isDot":false,"points":[[0,0],[\#(x),16]]}]"#.utf8)
    }
    for late in [true, false] {
      let context = ModelContext(try fixture.store())
      let a = DayEntry(body: "Hi", calendarDate: fixture.day, drawingData: ink(31))
      let b = DayEntry(body: "Yo", calendarDate: fixture.day, drawingData: ink(photo ? 32 : 31))
      a.createdAt = noon
      b.createdAt = noon
      let order = !late && reversed ? [b, a] : [a, b]
      context.insert(order[0])
      try context.save()
      if late {
        let c = DayEntry(body: "", calendarDate: fixture.day, drawingData: ink(photo ? 31 : 33, linked: photo))
        c.createdAt = noon.addingTimeInterval(5)
        context.insert(c)
        try #require(DayEntry.mergeSelectedDuplicates([a, c], in: context))
        #expect(DayEntry.prefers(b, a))
      }
      context.insert(order[1])
      try context.save()
      let survivor = a.persistentModelID
      #expect(DayEntry.mergeSelectedDuplicates(order, in: context) == (photo && !late))
      let saved = try DayEntry.records(on: fixture.day, in: context)
      #expect(saved.contains { $0.persistentModelID == survivor })
    }
  }

  @Test func backupDecimalsMatchTheOriginalPointsButOtherStrokeFieldsStillMatter() throws {
    let link = String(decoding: try JSONEncoder().encode(fixture.kept), as: UTF8.self)
    let linked = Data(#"[{"photo":\#(link),"isDot":false,"points":[[0.03912752872656067,16],[31,16]]}]"#.utf8)
    let plain = Data(#"[{"points":[[0.039127528726560667,16],[31,16]],"isDot":false}]"#.utf8)
    let target = DayEntry(body: "", calendarDate: fixture.day, drawingData: plain)
    let source = DayEntry(body: "", calendarDate: fixture.day, drawingData: linked)
    #expect(DayEntry.mergeDoodles(from: source, into: target))
    #expect(target.drawingBytes == [linked])
    source.drawingData = Data(#"[{"points":[[0.039127528726560667,16],[31,16]],"isDot":true}]"#.utf8)
    #expect(DayEntry.mergeDoodles(from: source, into: target))
    #expect(target.doodleCount == 2)
    source.drawingData = Data(#"[{"points":[[0.04,16],[31,16]],"isDot":false}]"#.utf8)
    #expect(DayEntry.mergeDoodles(from: source, into: target))
    #expect(target.doodleCount == 3)
  }
}
