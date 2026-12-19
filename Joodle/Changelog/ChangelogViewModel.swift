//
//  ChangelogViewModel.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import Foundation
import SwiftUI

/// ViewModel for managing changelog data and state
@MainActor
final class ChangelogViewModel: ObservableObject {

    // MARK: - Published Properties

    /// List of changelog index entries (lightweight, without full markdown)
    @Published private(set) var changelogIndex: [ChangelogIndexEntry] = []

    @Published private(set) var isLoadingIndex = false
    @Published private(set) var indexFailed = false

    private let service: RemoteChangelogService

    init(service: RemoteChangelogService = .shared) {
        self.service = service
        loadBundledDataAsFallback()
    }

    func fetchChangelogIndex(forceRefresh: Bool = false) async {
        guard !isLoadingIndex else { return }
        isLoadingIndex = true
        defer { isLoadingIndex = false }
        indexFailed = false
        do {
            changelogIndex = try await service.fetchChangelogIndex(forceRefresh: forceRefresh)
        } catch {
            guard !Task.isCancelled else { return }
            indexFailed = true
            if let cached = await service.getCachedIndex() {
                changelogIndex = cached
            }
        }
    }

    func fetchChangelogDetail(for row: ChangelogIndexEntry, forceRefresh: Bool = false) async throws -> ChangelogEntry {
        do {
            let markdown = try await service.fetchChangelogDetail(version: row.version, forceRefresh: forceRefresh)
            guard let entry = await service.convertToChangelogEntry(row, markdown: markdown) else {
                throw ChangelogServiceError.decodingError(URLError(.cannotParseResponse))
            }
            return entry
        } catch {
            if let bundled = ChangelogData.entry(for: row.version) {
                return bundled
            }
            throw error
        }
    }

    var latestEntry: ChangelogIndexEntry? {
        changelogIndex.first
    }

    private func loadBundledDataAsFallback() {
        changelogIndex = ChangelogData.entries.map { entry in
            ChangelogIndexEntry(
                version: entry.version,
                date: formatDate(entry.date),
                headerImageURLs: entry.headerImageURLs.isEmpty ? nil : entry.headerImageURLs.map(\.absoluteString)
            )
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
