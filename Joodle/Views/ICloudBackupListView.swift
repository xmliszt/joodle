import SwiftUI
import SwiftData

struct ICloudBackupListView: View {
  @Environment(\.modelContext) private var modelContext
  private let activity = BackupActivity.shared

  @State private var backups: [BackupManager.BackupFile] = []
  @State private var isLoading = true
  @State private var loadError: String?

  @State private var pendingRestore: (file: BackupManager.BackupFile, plan: BackupManager.RestorePlan)?
  @State private var pendingDelete: BackupManager.BackupFile?

  @State private var resultMessage: String?
  @State private var showResultAlert = false

  private static let byteFormatter: ByteCountFormatter = {
    let f = ByteCountFormatter()
    f.countStyle = .file
    return f
  }()

  private static func formatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
  }

  var body: some View {
    Group {
      if isLoading || activity.isRestoring {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let error = loadError {
        ContentUnavailableView("Couldn't load backups", systemImage: "exclamationmark.icloud", description: Text(error))
      } else if backups.isEmpty {
        ContentUnavailableView("No backups yet", systemImage: "icloud")
      } else {
        List {
          Section {
            ForEach(backups) { file in
              Button {
                prepareRestore(file)
              } label: {
                HStack {
                  Text(Self.formatDate(file.createdAt))
                    .foregroundColor(.primary)
                  Spacer()
                  Text(Self.byteFormatter.string(fromByteCount: file.sizeBytes))
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
              }
              .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
              .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                  pendingDelete = file
                } label: {
                  Image(systemName: "trash")
                }
                .tint(.red)
              }
            }
          } footer: {
            Text("Tap a backup to restore. Restoring will replace all current entries with the contents of that backup.")
          }
        }
        .sensorBarListMargin()
      }
    }
    .navigationTitle("iCloud Backups")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(activity.isRestoring)
    .task { await loadBackups() }
    .alert(
      "Restore from this backup?",
      isPresented: Binding(
        get: { pendingRestore != nil },
        // Each button clears the plan. SwiftUI sets this again after the action, when "Try again" may have a new one.
        set: { _ in }
      ),
      presenting: pendingRestore
    ) { request in
      if request.plan.cloudPhotoCount > 0 {
        Button("Try again") { prepareRestore(request.file) }
      }
      if request.plan.missingPhotoCount > 0 || request.plan.cloudPhotoCount > 0 {
        Button("Restore without them", role: .destructive) { restore(request.plan) }
      } else {
        Button("Restore", role: .destructive) { restore(request.plan) }
      }
      Button("Cancel", role: .cancel) { pendingRestore = nil }
    } message: { request in
      Text(Self.restoreMessage(
        missingPhotoCount: request.plan.missingPhotoCount, cloudPhotoCount: request.plan.cloudPhotoCount,
        date: Self.formatDate(request.file.createdAt)))
    }
    .alert(
      "Delete this backup?",
      isPresented: Binding(
        get: { pendingDelete != nil },
        set: { if !$0 { pendingDelete = nil } }
      ),
      presenting: pendingDelete
    ) { file in
      Button("Delete", role: .destructive) { delete(file) }
      Button("Cancel", role: .cancel) { pendingDelete = nil }
    } message: { file in
      Text("The backup from \(Self.formatDate(file.createdAt)) will be removed from iCloud Drive.")
    }
    .alert("iCloud Backup", isPresented: $showResultAlert) {
      Button("OK", role: .cancel) { }
    } message: {
      Text(resultMessage ?? "")
    }
  }

  /// Return the question before a restore, which always says that all entries are replaced.
  static func restoreMessage(missingPhotoCount: Int, cloudPhotoCount: Int, date: String) -> String {
    let replacement = missingPhotoCount > 0
      ? String(localized: "\(missingPhotoCount) photos are missing. Their doodles will be restored as lines. The backup from \(date) will permanently replace all current entries. This cannot be undone.")
      : String(localized: "This will permanently replace all current entries with the backup from \(date). This cannot be undone.")
    guard cloudPhotoCount > 0 else { return replacement }
    return String(localized: "\(cloudPhotoCount) photos are still in iCloud. Check your connection and try again.") + "\n\n" + replacement
  }

  private func loadBackups() async {
    isLoading = true
    loadError = nil
    let result: Result<[BackupManager.BackupFile], Error> = await Task.detached(priority: .userInitiated) {
      do {
        return .success(try BackupManager.shared.listICloudBackups())
      } catch {
        return .failure(error)
      }
    }.value
    switch result {
    case .success(let files):
      backups = files
    case .failure(let error):
      if case BackupManager.BackupError.ubiquityUnavailable = error {
        loadError = String(localized: "iCloud Drive is not available for Joodle")
      } else {
        loadError = error.localizedDescription
      }
    }
    isLoading = false
  }

  private func delete(_ file: BackupManager.BackupFile) {
    pendingDelete = nil
    Task {
      do {
        try await BackupManager.withBackgroundTime("DeleteBackup") {
          try BackupManager.shared.deleteBackup(at: file.url)
        }
        backups.removeAll { $0.id == file.id }
        try? await BackupManager.withBackgroundTime("CleanBackupPhotos") {
          try BackupManager.shared.cleanPhotos(in: file.url.deletingLastPathComponent(), now: .now)
        }
      } catch {
        resultMessage = String(localized: "Couldn't delete backup: \(error.localizedDescription)")
        showResultAlert = true
      }
    }
  }

  private func prepareRestore(_ file: BackupManager.BackupFile) {
    pendingRestore = nil
    let container = modelContext.container
    isLoading = true
    Task {
      defer { isLoading = false }
      do {
        let plan = try await BackupManager.withBackgroundTime("PrepareRestore") {
          try BackupManager.shared.prepareRestore(from: file.url, into: container)
        }
        pendingRestore = (file, plan)
      } catch {
        restoreFailed(error)
      }
    }
  }

  private func restore(_ plan: BackupManager.RestorePlan) {
    pendingRestore = nil
    let container = modelContext.container
    activity.isRestoring = true
    Task {
      defer { activity.isRestoring = false }
      do {
        let result = try await BackupManager.withBackgroundTime("RestoreBackup") {
          try BackupManager.shared.restoreBackup(plan, into: container)
        }
        AnalyticsManager.shared.trackDataImported(entryCount: result.entryCount)
        WidgetHelper.shared.updateWidgetData(in: container.mainContext)
        resultMessage = result.hasOnlyMoods
          ? String(localized: "This backup has only moods. Your doodles and notes were kept, and any newer moods were added.")
          : String(localized: "Restored \(result.entryCount) entries from backup.")
        showResultAlert = true
      } catch {
        restoreFailed(error)
      }
    }
  }

  private func restoreFailed(_ error: Error) {
    AnalyticsManager.shared.trackDataImportFailed(errorMessage: error.localizedDescription)
    resultMessage = String(localized: "Restore failed: \(error.localizedDescription)")
    showResultAlert = true
  }
}
