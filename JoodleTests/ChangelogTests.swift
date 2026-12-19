import Foundation
import Testing
@testable import Joodle

private final class ChangelogProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let body: String
        let status: Int
        switch url.lastPathComponent {
        case "joodle":
            status = 200
            body = #"{"changelogs":[{"version":"2.10.233","date":"2026-8-27","headerImageURL":["https://example.org/image.webp"]}]}"#
        case "2.10.233":
            status = 200
            body = #"{"version":"2.10.233","date":"2026-8-27","markdown":"Notes"}"#
        case "2.9.226":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case "2.11":
            status = 404
            body = #"{"error":"Changelog not found"}"#
        case "2.14":
            status = 200
            body = #"{"version":"2.14","markdown":"#
        case "2.13":
            status = 200
            body = #"{"version":"2.13","date":"2026-12-14","markdown":" "}"#
        default:
            status = 503
            body = ""
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
struct ChangelogTests {
    private func service(directory: URL? = nil) -> RemoteChangelogService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChangelogProtocol.self]
        return RemoteChangelogService(session: URLSession(configuration: configuration), cacheDirectory: directory)
    }

    private func makeCacheDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func distinguishesMissingUnreadableAndUnavailableDetails() async {
        let model = ChangelogViewModel(service: service())
        let expected: [String: ChangelogLoadFailure] = [
            "2.9.226": .unavailable, "2.11": .missing, "2.12": .unavailable,
            "2.13": .unreadable, "2.14": .unreadable
        ]
        for (version, failure) in expected {
            let row = ChangelogIndexEntry(version: version, date: "2026-9-21", headerImageURLs: nil)
            do {
                _ = try await model.fetchChangelogDetail(for: row)
                Issue.record("Unexpected content for \(version)")
            } catch {
                #expect(error is ChangelogServiceError)
                #expect(ChangelogLoadFailure(error) == failure)
            }
        }
    }

    @Test func retryRepairsInvalidSavedDateForExactVersion() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let locale = LocaleProvider.currentLanguageCode
        let file = directory.appendingPathComponent("index_\(locale).json")
        let invalid = #"[{"version":"2.10.233","date":"bad-date"}]"#
        try invalid.write(to: file, atomically: true, encoding: .utf8)
        let remote = service(directory: directory)
        let model = ChangelogViewModel(service: remote)
        let rows = await remote.getCachedIndex()
        let row = try #require(rows?.first)
        do {
            _ = try await model.fetchChangelogDetail(for: row)
            Issue.record("Accepted an invalid date")
        } catch {
            #expect(ChangelogLoadFailure(error) == .unreadable)
        }
        let entry = try await model.fetchChangelogDetail(for: row, forceRefresh: true)
        #expect(entry.version == "2.10.233")
        #expect(entry.markdownContent == "Notes")
        #expect(entry.headerImageURLs.first?.absoluteString == "https://example.org/image.webp")
        #expect(model.changelogIndex.first?.date == "2026-8-27")
        let restored = service(directory: directory)
        let saved = await restored.getCachedIndex()
        #expect(saved?.first?.date == "2026-8-27")
        let otherBuild = ChangelogIndexEntry(version: "2.10.232", date: "bad-date", headerImageURLs: nil)
        do {
            _ = try await model.fetchChangelogDetail(for: otherBuild, forceRefresh: true)
            Issue.record("Used another build's metadata")
        } catch {
            #expect(ChangelogLoadFailure(error) == .missing)
        }
    }

    @Test func livePreviewRejectsWarmCacheOnFailureWhileSettingsKeepsIt() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = ChangelogViewModel(service: service(directory: directory))
        for version in ["2.11", "2.12", "2.10.233"] {
            let file = directory.appendingPathComponent("\(version)_\(LocaleProvider.currentLanguageCode).md")
            try "Saved".write(to: file, atomically: true, encoding: .utf8)
            let row = ChangelogIndexEntry(version: version, date: "2026-8-27", headerImageURLs: nil)
            let cached = try await model.fetchChangelogDetail(for: row)
            #expect(cached.markdownContent == "Saved")
            do {
                let live = try await model.fetchLivePreview(for: version)
                #expect(version == "2.10.233")
                #expect(live.markdownContent == "Notes")
            } catch ChangelogServiceError.notFound {
                #expect(version == "2.11")
            } catch ChangelogServiceError.serverError(503) {
                #expect(version == "2.12")
            }
            let saved = try await model.fetchChangelogDetail(for: row)
            #expect(saved.markdownContent == "Saved")
        }
    }

    @Test func headerUsesViewLocaleForDateAndVersion() throws {
        let row = ChangelogIndexEntry(version: "2.13", date: "2026-12-14", headerImageURLs: nil)
        let entry = ChangelogEntry(version: row.version, major: 2, minor: 13,
                                   date: try #require(row.parsedDate), markdownContent: "Notes")
        #expect(entry.displayHeader(locale: Locale(identifier: "en_US")) == "DECEMBER 14, 2026 · VERSION 2.13")
        #expect(entry.displayHeader(locale: Locale(identifier: "ja")) == "2026年12月14日 · バージョン 2.13")
        #expect(entry.displayHeader(locale: Locale(identifier: "fr")) == "14 DÉCEMBRE 2026 · VERSION 2.13")
        #expect(entry.displayHeader(locale: Locale(identifier: "tr")) == "14 ARALIK 2026 · SÜRÜM 2.13")
    }

    @Test func readsMixedHeaderShapesAndPreservesSingleImage() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = """
        [{"version":"1.14.111","date":"2026-3-14","headerImageURL":"https://example.org/legacy.png"},
         {"version":"1.13.103","date":"2026-3-7","headerImageURL":["https://example.org/1.png","https://example.org/2.png"]},
         {"version":"1.12.102","date":"2026-2-28","headerImageURL":null},
         {"version":"1.11.99","date":"2026-2-21"}]
        """
        try index.write(to: directory.appendingPathComponent("index_ja.json"), atomically: true, encoding: .utf8)
        let remote = service(directory: directory)
        let rows = await remote.getCachedIndex(locale: "ja")
        #expect(rows?.map(\.headerImageURLs) == [
            ["https://example.org/legacy.png"], ["https://example.org/1.png", "https://example.org/2.png"], nil, nil
        ])
        #expect(await remote.getCachedIndex(locale: "en") == nil)
    }

    @Test func unscopedFilesAreOnlyAnEnglishFallback() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = #"[{"version":"1.13.103","date":"2026-3-7","headerImageURL":"https://example.org/old.png"}]"#
        try index.write(to: directory.appendingPathComponent("index.json"), atomically: true, encoding: .utf8)
        try "English".write(to: directory.appendingPathComponent("1.13.103.md"), atomically: true, encoding: .utf8)
        let scopedIndex = directory.appendingPathComponent("index_en.json")
        let scopedNotes = directory.appendingPathComponent("1.13.103_en.md")
        let remote = service(directory: directory)
        for language in ["fr", "ja", "ko", "tr", "zh-Hans", "zh-Hant"] {
            #expect(await remote.getCachedIndex(locale: language) == nil)
            await #expect(throws: ChangelogServiceError.self) {
                try await remote.fetchChangelogDetail(version: "1.13.103", locale: language)
            }
        }
        #expect(await remote.getCachedIndex(locale: "en")?.first?.headerImageURLs == ["https://example.org/old.png"])
        #expect(try await remote.fetchChangelogDetail(version: "1.13.103", locale: "en") == "English")
        try "broken".write(to: scopedIndex, atomically: true, encoding: .utf8)
        try " ".write(to: scopedNotes, atomically: true, encoding: .utf8)
        let damaged = service(directory: directory)
        #expect(await damaged.getCachedIndex(locale: "en")?.first?.version == "1.13.103")
        #expect(try await damaged.fetchChangelogDetail(version: "1.13.103", locale: "en") == "English")
        let updated = #"[{"version":"2.13","date":"2026-12-14"}]"#
        try updated.write(to: scopedIndex, atomically: true, encoding: .utf8)
        try "Updated".write(to: scopedNotes, atomically: true, encoding: .utf8)
        let restored = service(directory: directory)
        #expect(await restored.getCachedIndex(locale: "en")?.first?.version == "2.13")
        #expect(try await restored.fetchChangelogDetail(version: "1.13.103", locale: "en") == "Updated")
    }

    @Test func failedRefreshKeepsUsableNotes() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let remote = service(directory: directory)
        for version in ["2.9.226", "2.11", "2.12", "2.13", "2.14"] {
            let file = directory.appendingPathComponent("\(version)_fr.md")
            try "Enregistré".write(to: file, atomically: true, encoding: .utf8)
            let notes = try await remote.fetchChangelogDetail(version: version, forceRefresh: true, locale: "fr")
            #expect(notes == "Enregistré")
            #expect(try String(contentsOf: file, encoding: .utf8) == "Enregistré")
        }
    }

    @Test func restoresOnlyMatchingLanguageAndKeepsExactBuildAndHeaders() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = service(directory: directory)
        _ = try await source.fetchChangelogIndex(locale: "ja")
        #expect(await source.getCachedIndex(locale: "fr") == nil)
        let restored = service(directory: directory)
        let rows = await restored.getCachedIndex(locale: "ja")
        let row = try #require(rows?.first)
        let model = ChangelogViewModel(service: restored)
        let entry = try await model.fetchChangelogDetail(for: row)
        #expect(entry.displayVersion == "2.10")
        #expect(entry.build == 233)
        #expect(entry.markdownContent == "Notes")
        #expect(entry.headerImageURLs.first?.absoluteString == "https://example.org/image.webp")
    }

    @Test func pullToRefreshRevalidatesSavedNotes() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("2.10.233_ja.md")
        try "Saved".write(to: file, atomically: true, encoding: .utf8)
        let remote = service(directory: directory)
        _ = try await remote.fetchChangelogIndex(forceRefresh: true, locale: "ja")
        let updated = try await remote.fetchChangelogDetail(version: "2.10.233", locale: "ja")
        #expect(updated == "Notes")
        #expect(try String(contentsOf: file, encoding: .utf8) == "Notes")
    }

    @Test func ignoresBlankSavedContentAndReadsValidOfflineCopy() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("2.12_tr.md")
        try "  ".write(to: file, atomically: true, encoding: .utf8)
        let remote = service(directory: directory)
        await #expect(throws: ChangelogServiceError.self) {
            try await remote.fetchChangelogDetail(version: "2.12", locale: "tr")
        }
        try "Saved".write(to: file, atomically: true, encoding: .utf8)
        let saved = try await remote.fetchChangelogDetail(version: "2.12", locale: "tr")
        #expect(saved == "Saved")
        await #expect(throws: ChangelogServiceError.self) {
            try await remote.fetchChangelogDetail(version: "2.12", locale: "ko")
        }
    }
}
