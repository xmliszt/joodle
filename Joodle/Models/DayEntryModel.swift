//
//  DayEntryModel.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import Foundation
import SwiftData

@Model
final class DayEntry {
  /// The unique identifier for this entry in "yyyy-MM-dd" format
  /// This is the SINGLE SOURCE OF TRUTH for the entry's date - timezone-agnostic.
  /// Once set, it represents that calendar day forever, regardless of timezone changes.
  /// Note: Uniqueness is enforced in code during creation, not via @Attribute(.unique)
  /// to allow lightweight schema migration from older versions without dateString
  var dateString: String = ""

  var body: String = ""

  /// New rows use noon UTC plus 1…1,799 random whole seconds to break merge ties across devices.
  /// Keep this value for the life of the row. Use dateString or calendarDate to identify the day.
  var createdAt: Date = Date()

  var drawingData: Data?

  // Pre-rendered thumbnails for optimized display
  var drawingThumbnail20: Data?
  var drawingThumbnail200: Data?  // 200px for grid and detail views

  /// Additional doodles beyond the first, JSON-encoded `[Doodle]`.
  /// The FIRST doodle for a day is always stored on the scalar `drawingData`/
  /// `drawingThumbnail20`/`drawingThumbnail200` fields above (so all existing
  /// read paths — grid, widgets, backup — keep working unchanged); doodles 2…N
  /// live here. Access the full ordered list via `doodles`, never these two
  /// representations directly. Nil means the day has at most one doodle.
  /// Optional with a nil default so it's a lightweight additive schema change
  /// (CloudKit-safe, no migration needed).
  var extraDoodlesData: Data?

  // MARK: - Legacy thumbnail (kept for migration cleanup, will be removed in future version)
  // This property exists only to allow the migration to nil it out and reclaim storage
  // DO NOT USE - it is deprecated and will be removed
  var drawingThumbnail1080: Data?

  // MARK: - Initialization

  private static func newTimestamp(for day: CalendarDate) -> Date {
    let noon = stringToDate(day.dateString) ?? day.displayDate
    return noon.addingTimeInterval(TimeInterval(Int.random(in: 1...1799)))
  }

  /// Creates a new DayEntry for a specific calendar date (preferred initializer)
  /// - Parameters:
  ///   - body: The text content of the entry
  ///   - calendarDate: The timezone-agnostic calendar date for this entry
  ///   - drawingData: Optional drawing data
  init(body: String, calendarDate: CalendarDate, drawingData: Data? = nil) {
    self.body = body
    self.dateString = calendarDate.dateString
    self.createdAt = Self.newTimestamp(for: calendarDate)
    self.drawingData = drawingData
    self.drawingThumbnail20 = nil
    self.drawingThumbnail200 = nil
  }

  /// Creates a new DayEntry for a specific date
  /// - Parameters:
  ///   - body: The text content of the entry
  ///   - date: The date this entry represents (will be converted to dateString using local calendar)
  ///   - drawingData: Optional drawing data
  /// - Note: Prefer using `init(body:calendarDate:drawingData:)` for new code
  init(body: String, createdAt date: Date, drawingData: Data? = nil) {
    self.body = body
    let day = CalendarDate.from(date)
    self.dateString = day.dateString
    self.createdAt = Self.newTimestamp(for: day)
    self.drawingData = drawingData
    self.drawingThumbnail20 = nil
    self.drawingThumbnail200 = nil
  }

  // MARK: - CalendarDate Integration

  /// Type-safe accessor for the calendar date (preferred for all date operations)
  /// Returns nil only if dateString is malformed (should not happen in practice)
  var calendarDate: CalendarDate? {
    CalendarDate(dateString: dateString)
  }

  /// Returns a Date representation of this entry's date (at start of day in user's current timezone)
  /// Use this for display purposes, countdown calculations, and when you need a Date object
  var displayDate: Date {
    calendarDate?.displayDate ?? createdAt
  }

  /// Returns a formatted display string for the date in "d MMMM yyyy" format (e.g., "25 December 2025")
  var dateToDisplayString: String {
    calendarDate?.displayString ?? dateString
  }

  /// Returns the year component of this entry
  var year: Int {
    calendarDate?.year ?? Calendar.current.component(.year, from: createdAt)
  }

  /// Returns the month component of this entry (1-12)
  var month: Int {
    calendarDate?.month ?? Calendar.current.component(.month, from: createdAt)
  }

  /// Returns the day component of this entry (1-31)
  var day: Int {
    calendarDate?.day ?? Calendar.current.component(.day, from: createdAt)
  }

  /// Check if this entry is for today
  var isToday: Bool {
    calendarDate?.isToday ?? false
  }

  /// Check if this entry is for a future date
  var isFuture: Bool {
    calendarDate?.isFuture ?? false
  }

  /// Check if this entry is for a past date
  var isPast: Bool {
    calendarDate?.isPast ?? true
  }

  /// Checks if this entry matches a given CalendarDate
  /// - Parameter calendarDate: The calendar date to compare against
  /// - Returns: True if this entry represents the same calendar day
  func matches(calendarDate: CalendarDate) -> Bool {
    return dateString == calendarDate.dateString
  }

  /// Checks if this entry matches a given date (using dateString comparison)
  /// - Parameter date: The date to compare against
  /// - Returns: True if this entry represents the same calendar day
  func matches(date: Date) -> Bool {
    return dateString == CalendarDate.from(date).dateString
  }

  // MARK: - Date String Conversion Helpers (Legacy Support)

  /// UTC DateFormatter for creating stable Date objects from dateString
  private static let utcDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter
  }()

  /// Converts a Date to a dateString using the current calendar/timezone
  /// - Parameter date: The date to convert
  /// - Returns: A string in "yyyy-MM-dd" format representing the local calendar date
  /// - Note: Prefer using `CalendarDate.from(date).dateString` for new code
  static func dateToString(_ date: Date) -> String {
    CalendarDate.from(date).dateString
  }

  /// Converts a dateString back to a Date (at noon UTC for internal storage stability)
  /// - Parameter dateString: A string in "yyyy-MM-dd" format
  /// - Returns: A Date representing noon UTC on that day, or nil if parsing fails
  static func stringToDate(_ dateString: String) -> Date? {
    return utcDateFormatter.date(from: "\(dateString) 12:00:00")
  }

  /// Converts a dateString to a Date at start of day in the user's current timezone
  /// This is appropriate for countdown calculations and display
  /// - Parameter dateString: A string in "yyyy-MM-dd" format
  /// - Returns: A Date representing start of day in current timezone, or nil if parsing fails
  /// - Note: Prefer using `CalendarDate(dateString:)?.displayDate` for new code
  static func stringToLocalDate(_ dateString: String) -> Date? {
    CalendarDate(dateString: dateString)?.displayDate
  }

  /// Converts a dateString to a display-friendly format (e.g., "25 December 2025")
  /// - Parameter dateString: A string in "yyyy-MM-dd" format
  /// - Returns: A formatted string in "d MMMM yyyy" format
  /// - Note: Prefer using `CalendarDate(dateString:)?.displayString` for new code
  static func formatDateStringForDisplay(_ dateString: String) -> String {
    CalendarDate(dateString: dateString)?.displayString ?? dateString
  }

  // MARK: - Multiple Doodles Per Day

  /// The maximum number of doodles a single day can hold.
  static let maxDoodlesPerDay = 3

  /// The day's doodles as an ordered list. Index 0 is the primary doodle backed
  /// by the scalar `drawingData`/thumbnail fields; indices 1… are decoded from
  /// `extraDoodlesData`. Returns `[]` when the day has no drawing.
  var doodles: [Doodle] {
    var result: [Doodle] = []
    if let data = drawingData, !data.isEmpty {
      result.append(
        Doodle(
          id: Self.primaryDoodleID(for: dateString),
          drawingData: data,
          thumbnail20: drawingThumbnail20,
          thumbnail200: drawingThumbnail200
        )
      )
    }
    for var doodle in decodedExtras ?? [] {
      if result.contains(where: { $0.id == doodle.id }) {
        doodle.id = Self.primaryDoodleID(for: "\(dateString)-\(result.count)")
      }
      result.append(doodle)
    }
    return result
  }

  /// Return the drawing bytes without faulting the primary thumbnails.
  var drawingBytes: [Data] {
    [drawingData].compactMap { $0 } + (decodedExtras ?? []).map(\.drawingData)
  }

  private var decodedExtras: [Doodle]? {
    guard let data = extraDoodlesData, !data.isEmpty else { return [] }
    if let decoded = Self.extrasCache.object(forKey: data as NSData) { return decoded.doodles }
    guard let doodles = try? JSONDecoder().decode([Doodle].self, from: data) else { return nil }
    Self.extrasCache.setObject(DecodedExtras(doodles: doodles), forKey: data as NSData)
    return doodles
  }

  private final class DecodedExtras: Sendable {
    let doodles: [Doodle]
    init(doodles: [Doodle]) { self.doodles = doodles }
  }

  /// The decoded extra doodles of the days read last, by their stored bytes.
  // The day on screen is read many times per frame while its sheet is dragged.
  private static let extrasCache: NSCache<NSData, DecodedExtras> = {
    let cache = NSCache<NSData, DecodedExtras>()
    cache.countLimit = 40
    return cache
  }()

  var editableExtras: [Doodle]? {
    guard let extras = decodedExtras,
          extras.count + (drawingData?.isEmpty == false ? 1 : 0) <= Self.maxDoodlesPerDay else { return nil }
    return extras
  }

  var canEditDoodles: Bool { editableExtras != nil }

  var isEmpty: Bool {
    body.isEmpty && drawingData?.isEmpty != false && extraDoodlesData?.isEmpty != false
  }

  /// Number of doodles on this day.
  var doodleCount: Int { doodles.count }

  /// Whether another doodle can be added to this day.
  var canAddDoodle: Bool { canEditDoodles && doodleCount < Self.maxDoodlesPerDay }

  /// An un-persisted `DayEntry` whose scalar drawing fields hold the doodle at
  /// `index`, so a share card renders that specific doodle instead of always the
  /// first. Returns `self` unchanged when `index` is 0, out of range, or the day
  /// has fewer than two doodles — i.e. whenever the primary doodle is already the
  /// right one to share. The returned copy is never inserted into a model context.
  func entryForSharingDoodle(at index: Int) -> DayEntry {
    let all = doodles
    guard all.count > 1, index > 0, all.indices.contains(index) else { return self }
    let selected = all[index]
    let copy = DayEntry(
      body: body,
      calendarDate: calendarDate ?? CalendarDate.from(createdAt),
      drawingData: selected.drawingData
    )
    copy.drawingThumbnail20 = selected.thumbnail20
    copy.drawingThumbnail200 = selected.thumbnail200
    return copy
  }

  /// Replaces the day's entire ordered doodle list, re-persisting the first as
  /// the primary scalar fields and the rest into `extraDoodlesData`. Excess
  /// beyond `maxDoodlesPerDay` is dropped. Passing `[]` clears all drawing data.
  func setDoodles(_ newDoodles: [Doodle]) {
    guard canEditDoodles else { return }
    let capped = Array(newDoodles.prefix(Self.maxDoodlesPerDay))
    if let primary = capped.first {
      drawingData = primary.drawingData
      drawingThumbnail20 = primary.thumbnail20
      drawingThumbnail200 = primary.thumbnail200
    } else {
      drawingData = nil
      drawingThumbnail20 = nil
      drawingThumbnail200 = nil
    }
    let extras = Array(capped.dropFirst())
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    extraDoodlesData = extras.isEmpty ? nil : try? encoder.encode(extras)
  }

  /// Appends a new doodle if under the per-day cap. No-op when already at the cap.
  @discardableResult
  func appendDoodle(drawingData: Data, thumbnail20: Data?, thumbnail200: Data?) -> Bool {
    var current = doodles
    guard canEditDoodles, current.count < Self.maxDoodlesPerDay else { return false }
    current.append(Doodle(drawingData: drawingData, thumbnail20: thumbnail20, thumbnail200: thumbnail200))
    setDoodles(current)
    return true
  }

  /// Overwrites the doodle at `index`, preserving its stable id. Appends when
  /// `index` is exactly one past the end (and under the cap); otherwise no-op.
  func updateDoodle(at index: Int, drawingData: Data, thumbnail20: Data?, thumbnail200: Data?) {
    var current = doodles
    if current.indices.contains(index) {
      current[index] = Doodle(
        id: current[index].id,
        drawingData: drawingData,
        thumbnail20: thumbnail20,
        thumbnail200: thumbnail200
      )
      setDoodles(current)
    } else if index == current.count {
      _ = appendDoodle(drawingData: drawingData, thumbnail20: thumbnail20, thumbnail200: thumbnail200)
    }
  }

  /// Removes the doodle at `index`, compacting the remaining ones (a removed
  /// primary is replaced by the next doodle). No-op for an out-of-range index.
  func removeDoodle(at index: Int) {
    var current = doodles
    guard current.indices.contains(index) else { return }
    current.remove(at: index)
    setDoodles(current)
  }

  private static func matchingDrawing(_ current: Data, _ incoming: Data) -> Data? {
    // Backups can remove a photo and reorder JSON keys. Compare the other fields by value.
    guard PhotoLink.mayBePresent(in: current) || PhotoLink.mayBePresent(in: incoming),
          var left = try? JSONSerialization.jsonObject(with: current) as? [[String: Any]],
          var right = try? JSONSerialization.jsonObject(with: incoming) as? [[String: Any]] else { return nil }
    let first = left.first?["photo"] as? NSDictionary
    let second = right.first?["photo"] as? NSDictionary
    guard first != nil || second != nil else { return nil }
    if let first, let second, first != second { return nil }
    if first != nil { left[0].removeValue(forKey: "photo") }
    if second != nil { right[0].removeValue(forKey: "photo") }
    if !NSArray(array: left).isEqual(to: right) {
      // A backup can write the same Double as a decimal that NSNumber compares differently.
      let decoder = JSONDecoder()
      guard let a = try? decoder.decode([DoodlePathData].self, from: current),
            let b = try? decoder.decode([DoodlePathData].self, from: incoming),
            a.map(\.points) == b.map(\.points) else { return nil }
      for index in left.indices {
        left[index].removeValue(forKey: "points")
        right[index].removeValue(forKey: "points")
      }
      guard NSArray(array: left).isEqual(to: right) else { return nil }
    }
    return first == nil ? incoming : current
  }

  private static func merge(_ source: [Doodle], into result: inout [Doodle], dateString: String) {
    nextDrawing: for var doodle in source {
      if result.contains(where: { $0.drawingData == doodle.drawingData }) { continue }
      var plainSlot: Int?
      for index in result.indices {
        let existing = result[index].drawingData
        guard let match = matchingDrawing(existing, doodle.drawingData) else { continue }
        if match == existing { continue nextDrawing }
        plainSlot = plainSlot ?? index
      }
      if let plainSlot {
        result[plainSlot].drawingData = doodle.drawingData
        continue
      }
      var suffix = result.count
      while result.contains(where: { $0.id == doodle.id }) {
        doodle.id = primaryDoodleID(for: "\(dateString)-\(suffix)")
        suffix += 1
      }
      result.append(doodle)
    }
  }

  /// Merge up to three drawings and report whether a drawing or photo was added.
  @discardableResult
  static func mergeDoodles(from source: DayEntry, into target: DayEntry) -> Bool {
    let original = target.doodles
    var targetDoodles = original
    merge(source.doodles, into: &targetDoodles, dateString: target.dateString)
    // The Year widget needs the primary thumbnail. Keep local caches out of the synced extras.
    let extras = targetDoodles.dropFirst().map { Doodle(id: $0.id, drawingData: $0.drawingData) }
    target.setDoodles(Array(targetDoodles.prefix(1)) + extras)
    return !original.elementsEqual(targetDoodles.prefix(maxDoodlesPerDay))
  }

  /// A stable, deterministic id for the primary doodle of a given date, so that
  /// re-reading `doodles` yields consistent SwiftUI identities (needed for the
  /// carousel cross-fade and card animations). FNV-1a over the dateString.
  private static func primaryDoodleID(for dateString: String) -> UUID {
    func fnv1a(seed: UInt64) -> UInt64 {
      var hash = seed
      for byte in dateString.utf8 {
        hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
      }
      return hash
    }
    let hi = fnv1a(seed: 0xcbf2_9ce4_8422_2325)
    let lo = fnv1a(seed: 0x8422_2325_cbf2_9ce4)
    let bytes = withUnsafeBytes(of: (hi.bigEndian, lo.bigEndian)) { Array($0) }
    return UUID(uuid: (
      bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
      bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
    ))
  }

  // MARK: - Merge Entries

  /// Merges multiple entries for the same date into one, deleting duplicates
  /// - Parameters:
  ///   - entries: Array of entries to merge (must have same dateString)
  ///   - modelContext: The SwiftData model context
  /// - Returns: The merged primary entry
  static func mergeAndCleanup(entries: [DayEntry], in modelContext: ModelContext) -> DayEntry {
    let sortedEntries = entries.sorted(by: prefers)

    guard let primaryEntry = sortedEntries.first else {
      fatalError("mergeAndCleanup called with empty array")
    }

    guard canMerge(entries) else { return primaryEntry }
    let duplicates = Array(sortedEntries.dropFirst())

    // Merge content from duplicates into primary entry
    for duplicate in duplicates {
      primaryEntry.mergeContent(from: duplicate)
      modelContext.delete(duplicate)
    }

    return primaryEntry
  }

  @discardableResult
  func mergeContent(from source: DayEntry) -> Bool {
    let addedDrawing = Self.mergeDoodles(from: source, into: self)
    let separator = "\n\n---\n\n"
    guard !source.body.isEmpty else { return addedDrawing }
    if body.isEmpty {
      body = source.body
      return true
    }
    let existing = Set(body.components(separatedBy: separator))
    let notes = source.body.components(separatedBy: separator).filter { !existing.contains($0) }
    guard !notes.isEmpty else { return addedDrawing }
    body += separator + notes.joined(separator: separator)
    return true
  }

  var contentScore: Int {
    let drawing = drawingData?.isEmpty == false ? 200 : 0
    let text = body.isEmpty ? 0 : 50 + min(body.count, 50)
    return drawing + text
  }

  static func prefers(_ lhs: DayEntry, _ rhs: DayEntry) -> Bool {
    let score = lhs.contentScore
    let otherScore = rhs.contentScore
    if score != otherScore { return score > otherScore }
    if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
    let left = lhs.doodles
    let right = rhs.doodles
    let drawings = left.map(\.drawingData)
    let otherDrawings = right.map(\.drawingData)
    if drawings != otherDrawings {
      return drawings.lexicographicallyPrecedes(otherDrawings) { $0.lexicographicallyPrecedes($1) }
    }
    for (a, b) in zip(left, right) {
      if a.id != b.id { return a.id.uuidString < b.id.uuidString }
    }
    return lhs.body.utf8.lexicographicallyPrecedes(rhs.body.utf8)
  }

  static func entriesByDate(_ entries: [DayEntry]) -> [String: DayEntry] {
    var result: [String: DayEntry] = [:]
    result.reserveCapacity(entries.count)
    for entry in entries {
      let key = entry.dateString
      if let current = result[key], !prefers(entry, current) { continue }
      result[key] = entry
    }
    return result
  }

  static func entries(for date: Date, in entries: [DayEntry]) -> [DayEntry] {
    let key = CalendarDate.from(date).dateString
    return entries.filter { $0.dateString == key }
  }

  static func preferredEntry(for date: Date, in entries: [DayEntry]) -> DayEntry? {
    Self.entries(for: date, in: entries).min(by: prefers)
  }

  static func canMerge(_ entries: [DayEntry], reserving slots: Int = 0) -> Bool {
    guard entries.allSatisfy(\.canEditDoodles) else { return false }
    let ranked = entries.sorted(by: prefers)
    if let first = ranked.first, let second = ranked.dropFirst().first {
      if !prefers(first, second) { return false }
      // A prior merge can add extras or restore a photo. Either can reverse the byte order.
      if first.createdAt == second.createdAt, first.contentScore == second.contentScore {
        if first.drawingData == second.drawingData { return false }
        for row in ranked where row.createdAt == first.createdAt {
          if row.drawingData.map(PhotoLink.mayBePresent) == true { return false }
        }
      }
    }
    var drawings = ranked.first?.doodles ?? []
    guard drawings.count + slots <= maxDoodlesPerDay else { return false }
    return ranked.dropFirst().allSatisfy { row in
      merge(row.doodles, into: &drawings, dateString: row.dateString)
      return drawings.count + slots <= maxDoodlesPerDay
    }
  }

  @discardableResult
  static func mergeSelectedDuplicates(
    _ entries: [DayEntry], in context: ModelContext,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) -> Bool {
    guard entries.count > 1, let first = entries.first,
      entries.allSatisfy({ $0.modelContext === context && !$0.isDeleted && $0.dateString == first.dateString }),
      canMerge(entries)
    else { return false }
    do {
      if context.hasChanges { try commit(context) }
      defer { if context.hasChanges { context.rollback() } }
      _ = mergeAndCleanup(entries: entries, in: context)
      try commit(context)
      return true
    } catch {
      return false
    }
  }

  @MainActor
  func deleteAllForSameDate(
    in container: ModelContainer, traces: TracedPhotoDeletion? = nil, commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws {
    let writer = container.mainContext
    if writer.hasChanges { try writer.save() }
    defer { if writer.hasChanges { writer.rollback() } }
    let key = dateString
    let matches = FetchDescriptor<DayEntry>(predicate: #Predicate { $0.dateString == key })
    let removed = try DoodlePhoto.deleteEntries(writer.fetch(matches), in: writer)
    try commit(writer)
    DoodlePhoto.deleteUnlinkedInBackground(removed, in: container, preferences: traces?.preferences ?? .shared)
  }
}

extension DayEntry {
  static func duplicatesToMerge(_ matches: [DayEntry], editing: Bool) -> [DayEntry] {
    editing || matches.count < 2 ? [] : matches
  }

  static func records(on date: CalendarDate, in context: ModelContext) throws -> [DayEntry] {
    let key = date.dateString
    return try context.fetch(FetchDescriptor<DayEntry>(predicate: #Predicate { $0.dateString == key }))
  }

  struct NoteDraft {
    let date: CalendarDate
    let entryID: PersistentIdentifier?
    let initialText: String

    init(date: Date, entry: DayEntry?, initialText: String) {
      self.date = CalendarDate.from(date)
      self.entryID = entry?.persistentModelID
      self.initialText = initialText
    }

    @discardableResult
    func save(
      _ text: String, in context: ModelContext,
      commit: (ModelContext) throws -> Void = { try $0.save() }
    ) throws -> Bool {
      guard text != initialText else { return false }
      if context.hasChanges { try commit(context) }
      defer { if context.hasChanges { context.rollback() } }
      guard let entry = try write(text, in: context) else { return false }
      if entry.isEmpty { context.delete(entry) }
      try commit(context)
      return true
    }

    /// Write the text to the day without saving `context`.
    /// - Returns: The entry that now has the text, or `nil` if there was nothing
    ///   to write.
    func write(_ text: String, in context: ModelContext) throws -> DayEntry? {
      guard text != initialText else { return nil }
      let matches = try DayEntry.records(on: date, in: context)
      let dayHasText = matches.contains { $0.body == text }
      if initialText.isEmpty && dayHasText { return nil }
      if let entry = matches.first(where: { $0.persistentModelID == entryID }),
        entry.body == initialText {
        entry.body = text
        return entry
      }
      guard !text.isEmpty, !dayHasText else { return nil }
      let added = DayEntry(body: text, calendarDate: date)
      context.insert(added)
      return added
    }
  }

  func swapTargets(for index: Int) -> [DrawingSlot] {
    guard canEditDoodles, let calendarDate, doodles.indices.contains(index) else { return [] }
    return doodles.indices.filter { abs($0 - index) == 1 }.map {
      DrawingSlot(date: calendarDate, entry: self, index: $0)
    }
  }

  struct DrawingSlot {
    let date: CalendarDate
    let entryID: PersistentIdentifier?
    let index: Int
    private let needsThumbnails: Bool
    let doodleID: UUID?
    let data: Data?

    init(date: CalendarDate, entry: DayEntry?, index: Int) {
      self.date = date
      self.entryID = entry?.persistentModelID
      self.index = index
      let doodles = entry?.doodles ?? []
      let doodle = doodles.indices.contains(index) ? doodles[index] : nil
      needsThumbnails = doodle?.thumbnail20 == nil || doodle?.thumbnail200 == nil
      doodleID = doodle?.id
      data = doodle?.drawingData
    }

    func matches(_ entry: DayEntry) -> Bool {
      guard entry.persistentModelID == entryID, entry.canEditDoodles else { return false }
      let doodles = entry.doodles
      if data == nil { return index == doodles.count && index < DayEntry.maxDoodlesPerDay }
      return doodles.indices.contains(index) && doodles[index].id == doodleID && doodles[index].drawingData == data
    }

    func doodle(in entry: DayEntry?) -> Doodle? {
      guard let entry, data != nil, matches(entry) else { return nil }
      return entry.doodles[index]
    }

    func moveSource(in context: ModelContext, requireUnique: Bool = false) throws -> DayEntry? {
      let rows = try DayEntry.records(on: date, in: context)
      guard data != nil, let source = rows.first(where: matches),
        rows.allSatisfy({ $0 === source || (requireUnique ? DayEntry.prefers(source, $0) : !DayEntry.prefers($0, source)) })
      else { return nil }
      return source
    }

    @MainActor
    func swap(
      with neighbor: DrawingSlot, in container: ModelContainer,
      commit: (ModelContext) throws -> Void = { try $0.save() }
    ) async throws {
      let writer = container.mainContext
      let promotes = min(index, neighbor.index) == 0
      let promoted = index == 0 ? neighbor : self
      let thumbnails = if promotes, promoted.needsThumbnails, let data = promoted.data {
        await DrawingThumbnailGenerator.shared.generateThumbnails(from: data)
      } else {
        (Data?.none, Data?.none)
      }
      if writer.hasChanges { try commit(writer) }
      guard abs(index - neighbor.index) == 1, let current = try moveSource(in: writer, requireUnique: true),
            neighbor.doodle(in: current) != nil else { throw PhotoError.staleDrawing }
      var drawings = current.doodles
      drawings.swapAt(index, neighbor.index)
      if promotes {
        // The date owns the primary ID. Give its old drawing the vacated extra ID.
        drawings[1].id = drawings[0].id
        drawings[0].thumbnail20 = drawings[0].thumbnail20 ?? thumbnails.0
        drawings[0].thumbnail200 = drawings[0].thumbnail200 ?? thumbnails.1
      }
      current.setDoodles(drawings)
      do {
        try commit(writer)
      } catch {
        writer.rollback()
        throw error
      }
    }

    @MainActor
    func save(
      _ bytes: Data?, in context: ModelContext, requireEmptySlot: Bool = false,
      traces: TracedPhotoDeletion? = nil,
      commit: (ModelContext) throws -> Void = { try $0.save() }
    ) throws -> DrawingSlot? {
      guard bytes != data else { return nil }
      let records = try DayEntry.records(on: date, in: context)
      if requireEmptySlot {
        guard data == nil, records.count <= 1,
              records.first.map(matches) ?? (entryID == nil && index == 0) else { return nil }
      }
      let replacement = try bytes.map(preservingUnknownPhoto)
      let target: DayEntry
      let savedIndex: Int
      var clearedSlot: DrawingSlot?
      var replaced: Data?
      if let current = records.first(where: matches) {
        target = current
        replaced = data
        savedIndex = index
        if let replacement {
          current.updateDoodle(at: index, drawingData: replacement, thumbnail20: nil, thumbnail200: nil)
        } else {
          current.removeDoodle(at: index)
          clearedSlot = DrawingSlot(date: date, entry: current.isEmpty ? nil : current, index: current.doodleCount)
          if current.isEmpty { context.delete(current) }
        }
      } else {
        guard photo == nil, bytes != nil || !hasPhotoReference else { throw PhotoError.staleDrawing }
        guard let replacement else { return nil }
        target = DayEntry(body: "", calendarDate: date, drawingData: replacement)
        context.insert(target)
        savedIndex = 0
      }
      try commit(context)
      if let replaced {
        DoodlePhoto.deleteUnlinkedInBackground(
          [replaced], keeping: replacement, in: context.container, preferences: traces?.preferences ?? .shared)
      }
      return clearedSlot ?? DrawingSlot(date: date, entry: target, index: savedIndex)
    }

    @discardableResult
    func applyThumbnails(_ small: Data?, _ large: Data?, in context: ModelContext) throws -> Bool {
      guard let data, let entry = try DayEntry.records(on: date, in: context).first(where: matches)
      else { return false }
      entry.updateDoodle(at: index, drawingData: data, thumbnail20: small, thumbnail200: large)
      try context.save()
      return true
    }
  }
}
