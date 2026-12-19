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

    @Test func failedAndEmptyDetailsReachRetry() async {
        let model = ChangelogViewModel(service: service())
        for version in ["2.12", "2.13"] {
            let row = ChangelogIndexEntry(version: version, date: "2026-9-21", headerImageURLs: nil)
            await #expect(throws: ChangelogServiceError.self) {
                try await model.fetchChangelogDetail(for: row)
            }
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
