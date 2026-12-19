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

    @Published private var publishedEntries: [ChangelogIndexEntry] = []

    var changelogIndex: [ChangelogIndexEntry] {
        guard let preview = service.internalEntry else { return publishedEntries }
        return [preview] + publishedEntries.filter { !VersionComparator.isSameRelease($0.version, preview.version) }
    }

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
            publishedEntries = try await service.fetchChangelogIndex(forceRefresh: forceRefresh)
        } catch {
            guard !Task.isCancelled else { return }
            indexFailed = true
            if let cached = await service.getCachedIndex() {
                publishedEntries = cached
            }
        }
    }

    func fetchChangelogDetail(for row: ChangelogIndexEntry, forceRefresh: Bool = false) async throws -> ChangelogEntry {
        do {
            let locale = LocaleProvider.currentLanguageCode
            var metadata = row
            if forceRefresh && row.parsedDate == nil {
                let index = try await service.fetchChangelogIndex(forceRefresh: true, locale: locale)
                guard let replacement = index.first(where: { $0.version == row.version }) else {
                    throw ChangelogServiceError.notFound
                }
                metadata = replacement
                if locale == LocaleProvider.currentLanguageCode {
                    publishedEntries = index
                }
            }
            return try await service.fetchArticle(for: metadata, forceRefresh: forceRefresh, locale: locale)
        } catch {
            if let bundled = ChangelogData.entry(for: row.version) {
                return bundled
            }
            throw error
        }
    }

    func fetchLivePreview(for version: String) async throws -> ChangelogEntry {
        try await service.fetchLivePreview(version: version)
    }

    var latestEntry: ChangelogIndexEntry? {
        publishedEntries.first
    }

    private func loadBundledDataAsFallback() {
        publishedEntries = ChangelogData.entries.map { entry in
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
