import Observation

/// The manual backup and the restore, which go on when their page is closed.
@MainActor @Observable
final class BackupActivity {
  static let shared = BackupActivity()
  var isBackingUp = false
  var isRestoring = false
  /// The result of the manual backup until the person has seen it.
  var backupMessage: String?

  private init() {}
}
