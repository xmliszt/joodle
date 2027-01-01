import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor final class PhotoSafetyTests {
  let fixture = DoodlePhotoTests()
  let suite = "PhotoSafety-\(UUID())"
  let preferences: UserPreferences

  init() throws {
    preferences = UserPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
  }

  deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

  func mirrored(_ user: String = "A") -> TracedPhotoDeletion {
    preferences.tracedPhotos(isMirrored: { _ in true }, identity: { user as NSString })
  }

  @Test func roleChangesSurviveRelaunchAndSyncOptOutRevokesOnlyDeletionPermission() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    var slot = try fixture.first(store)
    var replaced = Set<UUID>()
    for role in [PhotoLink.Role.traced, .kept] {
      var link = try #require(slot.photo)
      replaced.insert(link.photoID)
      link.role = role
      slot = try #require(try slot.save(paths: [fixture.line], photo: link, in: store, traces: deletion))
    }
    var adjusted = try #require(slot.photo)
    adjusted.dx += 1
    _ = try slot.save(paths: [fixture.line], photo: adjusted, in: store, traces: deletion)
    #expect(try fixture.photos(store).count == 3)
    let relaunched = UserPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
    #expect(Set(relaunched[pendingPhotos: account].replaced.keys) == replaced)
    let other = try #require(mirrored("B").account())
    #expect(relaunched[pendingPhotos: other].replaced.isEmpty)
    relaunched.pauseCloudSync()
    #expect(Set(relaunched[pendingPhotos: account].replaced.keys) == replaced)
    relaunched[pendingPhotos: account].requestDeletion(now: .now)
    relaunched.turnOffCloudSync()
    #expect(Set(relaunched[pendingPhotos: account].replaced.keys) == replaced)
    #expect(relaunched[pendingPhotos: account].removed.isEmpty)
  }

  @Test(arguments: [true, false])
  func theStoreDeterminesRetentionEvenIfTheAccountChanges(sync: Bool) throws {
    let store = try fixture.store()
    var user = "A"
    let deletion = preferences.tracedPhotos(isMirrored: { _ in sync }, identity: { user as NSString })
    let account = try #require(deletion.account())
    let slot = try fixture.first(store)
    user = "B"
    _ = try slot.save(paths: [fixture.line], photo: fixture.kept,
                      newImage: DoodlePhotoJPEG(square: fixture.square(8)), in: store, traces: deletion)
    #expect(try fixture.photos(store).count == (sync ? 2 : 1))
    #expect(preferences[pendingPhotos: account].replaced.isEmpty)
  }

  @Test func aFailedSaveNeverSchedulesTheOriginal() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let account = try #require(mirrored().account())
    #expect(throws: CocoaError.self) {
      try slot.save(paths: [fixture.line], photo: fixture.kept, newImage: DoodlePhotoJPEG(square: fixture.square(8)),
                    in: store, traces: mirrored(), commit: { _ in throw CocoaError(.fileWriteUnknown) })
    }
    #expect(preferences[pendingPhotos: account].replaced.isEmpty)
  }

  @Test func anUnknownRoleCannotBecomeADeletionCandidate() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let account = try #require(mirrored().account())
    let bytes = Data(#"[{"photo":{"photoID":"\#(UUID())","role":"future"}}]"#.utf8)
    DoodlePhoto.deleteUnlinkedInBackground(bytes, keeping: slot.data, in: store, traces: mirrored())
    #expect(preferences[pendingPhotos: account].replaced.isEmpty)
  }

  @Test(arguments: [(1, 2), (0, 1), (1, 1)])
  func bothOfflineDaysStillResolveAfterBothDevicesSendTheirPhotoChanges(indices: (Int, Int)) throws {
    let links = (0..<3).map { _ in PhotoLink(role: .kept) }
    let seed = try links.map { Doodle(drawingData: try fixture.drawing($0)) }
    let original = try DoodlePhotoJPEG(square: fixture.square(12))
    let replacement = try DoodlePhotoJPEG(square: fixture.square(24))
    let devices = try [fixture.store(), fixture.store()]
    var deleted = Set<UUID>()
    for (device, store) in devices.enumerated() {
      let entry = DayEntry(body: "", calendarDate: fixture.day)
      entry.setDoodles(seed)
      store.mainContext.insert(entry)
      for link in links {
        store.mainContext.insert(DoodlePhoto(photoID: link.photoID, imageData: original.data, createdAt: .now, role: "kept"))
      }
      try store.mainContext.save()
      let index = device == 0 ? indices.0 : indices.1
      let slot = DayEntry.DrawingSlot(date: fixture.day, entry: entry, index: index)
      var photo = links[index]
      let turn = indices.0 == indices.1 && device == 1
      if turn { photo.radians = 1 }
      let saved = try #require(try slot.save(paths: [fixture.line], photo: photo, newImage: turn ? nil : replacement,
                                             in: store, traces: mirrored()))
      #expect((saved.photo?.photoID == photo.photoID) == turn)
      let remaining = try fixture.photos(store).compactMap(\.photoID)
      deleted.formUnion(links.map(\.photoID).filter { !remaining.contains($0.uuidString) })
    }
    // Each device already has the photos inserted by the version of the day it would win.
    for store in devices {
      let writer = ModelContext(store)
      for id in deleted {
        try DoodlePhoto.rows(for: id, in: writer).forEach(writer.delete)
      }
      try writer.save()
      let entry = try #require(try DayEntry.records(on: fixture.day, in: writer).first)
      #expect(entry.doodleCount == 3)
      for drawing in entry.drawingBytes {
        #expect(try DoodlePhoto.resolve(drawing, in: writer) != nil)
      }
    }
  }
}
