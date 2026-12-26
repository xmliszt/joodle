//
//  RemoteChangelogService.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import Foundation

// MARK: - API Response Models

/// Response from the changelog index endpoint
struct ChangelogIndexResponse: Codable {
    let changelogs: [ChangelogIndexEntry]
}

/// Lightweight changelog entry for the index (without full markdown content)
struct ChangelogIndexEntry: Codable, Identifiable {
    let version: String
    let date: String
    let headerImageURLs: [String]?
    let media: [ChangelogMedia]?

    init(version: String, date: String, headerImageURLs: [String]?, media: [ChangelogMedia]? = nil) {
        self.version = version
        self.date = date
        self.headerImageURLs = headerImageURLs
        self.media = media
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case date
        case headerImageURLs = "headerImageURL"
        case media
    }

    var displayVersion: String {
        guard let v = versionComponents else { return version }
        return "\(v.major).\(v.minor)"
    }

    var id: String { version }

    /// Parse the date string into a Date object
    var parsedDate: Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: date)
    }

    /// Parse version components. The build is absent from 2.11 onward.
    var versionComponents: (major: Int, minor: Int, build: Int?)? {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return (parts[0], parts[1], parts.count > 2 ? parts[2] : nil)
    }
}

extension ChangelogIndexEntry {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(String.self, forKey: .version)
        date = try values.decode(String.self, forKey: .date)
        media = try? values.decode([ChangelogMedia].self, forKey: .media)
        if let singleURL = try? values.decode(String.self, forKey: .headerImageURLs) {
            headerImageURLs = [singleURL]
        } else {
            headerImageURLs = try values.decodeIfPresent([String].self, forKey: .headerImageURLs)
        }
    }
}

/// Response from the individual changelog endpoint
struct ChangelogDetailResponse: Codable {
    let version: String
    let date: String
    let headerImageURLs: [String]?
    let media: [ChangelogMedia]?
    let markdown: String

    var metadata: ChangelogIndexEntry {
        ChangelogIndexEntry(version: version, date: date, headerImageURLs: headerImageURLs, media: media)
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case date
        case headerImageURLs = "headerImageURL"
        case media
        case markdown
    }
}

// MARK: - Service Errors

enum ChangelogServiceError: LocalizedError {
    case invalidURL
    case networkError(Error)
    case decodingError(Error)
    case notFound
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "Invalid API URL")
        case .networkError(let error):
            return String(localized: "Network error: \(error.localizedDescription)")
        case .decodingError(let error):
            return String(localized: "Failed to parse response: \(error.localizedDescription)")
        case .notFound:
            return String(localized: "Changelog not found")
        case .serverError(let code):
            return String(localized: "Server error: \(code, format: .number.grouping(.never))")
        }
    }
}

// MARK: - Remote Changelog Service

/// Service for fetching changelogs from the remote API
actor RemoteChangelogService {
    static let shared = RemoteChangelogService(
        internalDetailURL: Bundle.main.object(forInfoDictionaryKey: "JoodleInternalChangelog214") as? String
    )

    /// The unpublished notes of the running version, only in internal builds that carry their URL.
    nonisolated let internalEntry: ChangelogIndexEntry?
    private let internalDetailURL: URL?

    // MARK: - Configuration

    /// Base URL for the changelog API. Debug builds can be pointed at a local
    /// portfolio dev server — see `AppEnvironment.apiBaseURL`.
    private var baseURL: String { "\(AppEnvironment.apiBaseURL)/api/changelogs/joodle" }
    private let cacheDirectory: URL?

    // MARK: - Caching

    private var indexCache: [ChangelogIndexEntry]?
    private var indexCacheTimestamp: Date?
    private var indexCacheLocale: String?

    private struct CachedDetail: Codable {
        let markdown: String
        let metadata: ChangelogIndexEntry?
    }

    private var detailCache: [String: CachedDetail] = [:]
    private var pendingRefresh: Set<String> = []

    /// Cache duration in seconds (5 minutes)
    private let cacheDuration: TimeInterval = 300

    /// Launch presentation waits on this fetch, so it gets a short leash rather
    /// than the default 60s: past the timeout the bundled notes are used, which
    /// is a far better outcome than a launch that decides what to show a minute
    /// after the user opened the app.
    private let session: URLSession

    private static func makeSession() -> URLSession {
      let configuration = URLSessionConfiguration.default
      configuration.timeoutIntervalForRequest = 5
      configuration.timeoutIntervalForResource = 10
      return URLSession(configuration: configuration)
    }

    init(session: URLSession = RemoteChangelogService.makeSession(),
         internalDetailURL: String? = nil,
         appVersion: String = AppEnvironment.appVersion,
         cacheDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Changelogs", isDirectory: true)) {
        if let internalDetailURL,
           let url = URL(string: internalDetailURL), url.scheme == "https", url.path == "/api/changelogs/joodle/\(appVersion)" {
            self.internalDetailURL = url
            internalEntry = ChangelogIndexEntry(
                version: appVersion, date: CalendarDate.today().dateString, headerImageURLs: nil)
        } else {
            self.internalDetailURL = nil
            internalEntry = nil
        }
        self.session = session
        self.cacheDirectory = cacheDirectory
    }

    // MARK: - Public API

    /// Fetch the changelog index (list of all changelogs without full content)
    func fetchChangelogIndex(forceRefresh: Bool = false, locale: String = LocaleProvider.currentLanguageCode) async throws -> [ChangelogIndexEntry] {
        // Return cached data if valid and not forcing refresh
        if !forceRefresh,
           let cached = indexCache,
           let timestamp = indexCacheTimestamp,
           indexCacheLocale == locale,
           Date().timeIntervalSince(timestamp) < cacheDuration {
            return cached
        }

        guard let url = localizedURL(locale: locale) else {
            throw ChangelogServiceError.invalidURL
        }

        do {
            let policy: URLRequest.CachePolicy = forceRefresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
            let (data, response) = try await session.data(for: URLRequest(url: url, cachePolicy: policy))

            guard let httpResponse = response as? HTTPURLResponse else {
                throw ChangelogServiceError.networkError(URLError(.badServerResponse))
            }

            guard httpResponse.statusCode == 200 else {
                throw ChangelogServiceError.serverError(httpResponse.statusCode)
            }

            let decoder = JSONDecoder()
            let indexResponse = try decoder.decode(ChangelogIndexResponse.self, from: data)

            // Sort by version (newest first)
            let sorted = indexResponse.changelogs.sorted { entry1, entry2 in
                VersionComparator.isGreaterThan(entry1.version, entry2.version)
            }

            // Update cache
            indexCache = sorted
            indexCacheTimestamp = Date()
            indexCacheLocale = locale
            if forceRefresh {
                pendingRefresh.formUnion(sorted.map { detailKey(version: $0.version, locale: locale) })
            }

            // Persist to disk for offline access
            persistIndexToDisk(sorted, locale: locale)

            return sorted
        } catch let error as ChangelogServiceError {
            throw error
        } catch let error as DecodingError {
            throw ChangelogServiceError.decodingError(error)
        } catch {
            throw ChangelogServiceError.networkError(error)
        }
    }

    /// Fetch the full markdown content for a specific version
    func fetchChangelogDetail(version: String, forceRefresh: Bool = false, locale: String = LocaleProvider.currentLanguageCode) async throws -> String {
        try await publishedDetail(version: version, forceRefresh: forceRefresh, locale: locale).markdown
    }

    private func publishedDetail(version: String, forceRefresh: Bool, locale: String) async throws -> CachedDetail {
        let cacheKey = detailKey(version: version, locale: locale)
        let cached = detailCache[cacheKey] ?? loadDetailFromDisk(version: version, locale: locale)
        let refresh = forceRefresh || pendingRefresh.contains(cacheKey)
        if !refresh, let cached {
            detailCache[cacheKey] = cached
            return cached
        }

        do {
            let policy: URLRequest.CachePolicy = refresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
            let response = try await requestDetail(version: version, locale: locale, cachePolicy: policy)
            let detail = CachedDetail(markdown: response.markdown, metadata: response.metadata)
            pendingRefresh.remove(cacheKey)
            detailCache[cacheKey] = detail
            persistDetailToDisk(detail, version: version, locale: locale)
            return detail
        } catch {
            if let cached { return cached }
            throw error
        }
    }

    func fetchArticle(for row: ChangelogIndexEntry, forceRefresh: Bool = false, locale: String = LocaleProvider.currentLanguageCode) async throws -> ChangelogEntry {
        if row.version == internalEntry?.version {
            return try await fetchLivePreview(version: row.version, locale: locale)
        }
        let detail = try await publishedDetail(version: row.version, forceRefresh: forceRefresh, locale: locale)
        let metadata = ChangelogIndexEntry(
            version: row.version, date: row.date, headerImageURLs: row.headerImageURLs,
            media: detail.metadata?.media ?? row.media
        )
        guard let entry = convertToChangelogEntry(metadata, markdown: detail.markdown) else {
            throw ChangelogServiceError.decodingError(URLError(.cannotParseResponse))
        }
        return entry
    }

    func fetchLivePreview(version: String, locale: String = LocaleProvider.currentLanguageCode) async throws -> ChangelogEntry {
        let preview = version == internalEntry?.version ? internalDetailURL : nil
        let detail = try await requestDetail(version: version, locale: locale, cachePolicy: .reloadIgnoringLocalCacheData, preview: preview)
        guard let entry = convertToChangelogEntry(detail.metadata, markdown: detail.markdown) else {
            throw ChangelogServiceError.decodingError(URLError(.cannotParseResponse))
        }
        return entry
    }

    private func requestDetail(version: String, locale: String, cachePolicy: URLRequest.CachePolicy, preview: URL? = nil) async throws -> ChangelogDetailResponse {
        guard let url = preview?.appending(queryItems: [URLQueryItem(name: "locale", value: locale)])
                ?? localizedURL(locale: locale, pathComponent: version) else {
            throw ChangelogServiceError.invalidURL
        }

        do {
            let (data, response) = try await session.data(for: URLRequest(url: url, cachePolicy: cachePolicy))

            guard let httpResponse = response as? HTTPURLResponse else {
                throw ChangelogServiceError.networkError(URLError(.badServerResponse))
            }

            if httpResponse.statusCode == 404 {
                throw ChangelogServiceError.notFound
            }

            guard httpResponse.statusCode == 200 else {
                throw ChangelogServiceError.serverError(httpResponse.statusCode)
            }

            let decoder = JSONDecoder()
            let detailResponse = try decoder.decode(ChangelogDetailResponse.self, from: data)

            guard detailResponse.version == version,
                  !detailResponse.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ChangelogServiceError.decodingError(URLError(.cannotParseResponse))
            }
            return detailResponse
        } catch let error as ChangelogServiceError {
            throw error
        } catch let error as DecodingError {
            throw ChangelogServiceError.decodingError(error)
        } catch {
            throw ChangelogServiceError.networkError(error)
        }
    }

    private func detailKey(version: String, locale: String) -> String {
        "\(version)::\(locale)"
    }

    /// Convert a remote index entry to a full ChangelogEntry
    func convertToChangelogEntry(_ indexEntry: ChangelogIndexEntry, markdown: String) -> ChangelogEntry? {
        guard let components = indexEntry.versionComponents,
              let date = indexEntry.parsedDate else {
            return nil
        }

        return ChangelogEntry(
            version: indexEntry.version,
            major: components.major,
            minor: components.minor,
            build: components.build,
            date: date,
            headerImageURLs: (indexEntry.headerImageURLs ?? []).compactMap { URL(string: $0) },
            media: indexEntry.media,
            markdownContent: markdown
        )
    }

    func getCachedIndex(locale: String = LocaleProvider.currentLanguageCode) -> [ChangelogIndexEntry]? {
        if indexCacheLocale == locale, let cached = indexCache {
            return cached
        }
        return loadIndexFromDisk(locale: locale)
    }

    private func ensureCacheDirectoryExists() {
        guard let cacheDir = cacheDirectory else { return }
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    private func persistIndexToDisk(_ entries: [ChangelogIndexEntry], locale: String) {
        ensureCacheDirectoryExists()
        guard let cacheDir = cacheDirectory else { return }

        let fileURL = cacheDir.appendingPathComponent("index_\(locale).json")

        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("⚠️ Failed to persist changelog index: \(error)")
        }
    }

    private func cacheFiles(name: String, locale: String, fileExtension: String) -> [URL] {
        guard let cacheDirectory else { return [] }
        let scoped = "\(name)_\(locale)"
        let names = locale == "en" ? [scoped, name] : [scoped]
        return names.map { cacheDirectory.appendingPathComponent($0).appendingPathExtension(fileExtension) }
    }

    private func loadIndexFromDisk(locale: String) -> [ChangelogIndexEntry]? {
        for url in cacheFiles(name: "index", locale: locale, fileExtension: "json") {
            guard let data = try? Data(contentsOf: url),
                  let entries = try? JSONDecoder().decode([ChangelogIndexEntry].self, from: data) else { continue }
            return entries
        }
        return nil
    }

    private func detailFile(version: String, locale: String) -> URL? {
        cacheDirectory?.appendingPathComponent("detail_\(version)_\(locale).json")
    }

    private func persistDetailToDisk(_ detail: CachedDetail, version: String, locale: String) {
        guard let file = detailFile(version: version, locale: locale) else { return }
        ensureCacheDirectoryExists()
        try? JSONEncoder().encode(detail).write(to: file, options: .atomic)
    }

    private func loadDetailFromDisk(version: String, locale: String) -> CachedDetail? {
        if let file = detailFile(version: version, locale: locale),
           let data = try? Data(contentsOf: file),
           let detail = try? JSONDecoder().decode(CachedDetail.self, from: data),
           detail.metadata?.version == version,
           !detail.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return detail
        }

        for url in cacheFiles(name: version, locale: locale, fileExtension: "md") {
            guard let markdown = try? String(contentsOf: url, encoding: .utf8),
                  !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            return CachedDetail(markdown: markdown, metadata: nil)
        }
        return nil
    }

    private func localizedURL(locale: String, pathComponent: String? = nil) -> URL? {
        guard var components = URLComponents(string: baseURL) else {
            return nil
        }

        if let pathComponent, !pathComponent.isEmpty {
            components.path += "/\(pathComponent)"
        }

        components.queryItems = [
            URLQueryItem(name: "locale", value: locale)
        ]
        return components.url
    }
}
