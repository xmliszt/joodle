import Foundation
import SwiftUI
import Testing
@testable import Joodle

private class ChangelogProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let body: String
        let status: Int
        switch url.lastPathComponent {
        case let version where url.host == "preview.example.org":
            status = 200
            body = #"{"version":"\#(version)","date":"2026-12-19","markdown":"Sticker Pack","media":[{"id":"sticker-pack","iphone":{"url":"https://example.org/phone.webp"}}]}"#
        case "joodle" where url.query == "locale=fr-CA":
            status = 200
            body = #"{"changelogs":[{"version":"2.15","date":"2026-12-20"}]}"#
        case "joodle":
            status = 200
            body = #"{"changelogs":[{"version":"2.10.233","date":"2026-8-27","headerImageURL":["https://example.org/image.webp"]}]}"#
        case "2.10.233":
            status = 200
            body = #"{"version":"2.10.233","date":"2026-8-27","markdown":"Notes"}"#
        case "2.9.226":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case "2.11" where request.cachePolicy == .reloadIgnoringLocalCacheData && url.query == "locale=retry":
            status = 200
            body = #"{"version":"2.11","date":"2026-8-30","markdown":"Recovered"}"#
        case "2.11":
            status = 404
            body = #"{"error":"Changelog not found"}"#
        case "2.14":
            status = 200
            body = #"{"version":"2.14","markdown":"#
        case "2.15":
            status = 200
            body = #"""
            {"version":"2.15","date":"2026-12-20","markdown":"Notes\n\n[joodle:media pack]: # \"Pack\"",
             "media":[{"id":"pack","iphone":{"url":"https://example.org/phone.webp"},
             "ipad":{"url":"https://example.org/pad.webp"}}]}
            """#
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

private final class OfflineChangelogProtocol: ChangelogProtocol {
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}

@MainActor
struct ChangelogTests {
    private func previewURL(version: String) -> String { "https://preview.example.org/api/changelogs/joodle/\(version)" }

    @Test func settingsOpensInternalNotesWithoutChangingPublishedHistory() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let remote = service(directory: directory, internalDetailURL: previewURL(version: "2.14"), appVersion: "2.14")
        let model = ChangelogViewModel(service: remote)
        await model.fetchChangelogIndex()
        #expect(model.changelogIndex.map(\.version) == ["2.14", "2.10.233"])
        #expect(model.latestEntry?.version == "2.10.233")
        let published = service(directory: directory)
        #expect(await published.getCachedIndex()?.map(\.version) == ["2.10.233"])
        let cached = directory.appendingPathComponent("2.14_\(LocaleProvider.currentLanguageCode).md")
        try "Published".write(to: cached, atomically: true, encoding: .utf8)
        let row = try #require(model.changelogIndex.first)
        let article = try await model.fetchChangelogDetail(for: row)
        #expect(article.markdownContent == "Sticker Pack")
        #expect(article.media?.first?.id == "sticker-pack")
        let original = try await published.fetchArticle(for: row)
        #expect(original.markdownContent == "Published")
        #expect(original.media == nil)
        let historical = try #require(model.changelogIndex.last)
        #expect(try await model.fetchChangelogDetail(for: historical).markdownContent == "Notes")
        #expect(service(internalDetailURL: previewURL(version: "2.14"), appVersion: "2.15").internalEntry == nil)
    }

    @Test func internalLaunchWaitsForOnboardingAndMarksSeenOnlyOnDismissal() async throws {
        let version = AppEnvironment.appVersion
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let remote = service(internalDetailURL: previewURL(version: version), appVersion: version)
        let manager = ChangelogManager(defaults: defaults, remoteService: remote)
        await manager.checkAndPrepareChangelog()
        #expect(!manager.shouldShowChangelog)
        defaults.set(true, forKey: "hasCompletedOnboarding")
        manager.lastSeenVersion = "2.13.267"
        #expect(manager.isChangelogDue)
        await manager.checkAndPrepareChangelog()
        #expect(manager.changelogToShow?.markdownContent == "Sticker Pack")
        #expect(manager.lastSeenVersion == "2.13.267")
        manager.markCurrentVersionAsSeen()
        let next = ChangelogManager(defaults: defaults, remoteService: remote)
        await next.checkAndPrepareChangelog()
        #expect(!next.isChangelogDue)
        #expect(next.changelogToShow == nil)
        #expect(next.hasSeenChangelog(for: "\(version).999"))
        #expect(try await ChangelogViewModel(service: remote).fetchLivePreview(for: version).markdownContent == "Sticker Pack")
    }

    @Test func retryAfterMissingContentRevalidatesTheDetail() async throws {
        let remote = service()
        let row = ChangelogIndexEntry(version: "2.11", date: "2026-8-30", headerImageURLs: nil)
        do {
            _ = try await remote.fetchArticle(for: row, locale: "retry")
            Issue.record("Expected missing content")
        } catch {
            #expect(ChangelogLoadFailure(error) == .missing)
        }
        let recovered = try await remote.fetchArticle(for: row, forceRefresh: true, locale: "retry")
        #expect(recovered.markdownContent == "Recovered")
    }

    @Test func articlePlacesDeviceArtworkAfterItsHeading() throws {
        let phone = ChangelogMedia.Variant(url: try #require(URL(string: "https://example.org/phone.webp")), width: 750, height: 1334)
        let pad = ChangelogMedia.Variant(url: try #require(URL(string: "https://example.org/pad.webp")), width: 2360, height: 1640)
        let video = ChangelogMedia.Variant(url: try #require(URL(string: "https://example.org/feature.mp4")), width: 900, height: 500)
        let media = [
            ChangelogMedia(id: "second", iphone: video, ipad: video),
            ChangelogMedia(id: "first", iphone: phone, ipad: pad)
        ]
        let markdown = """
        ### Stickers

        [joodle:media first]: # "The Sticker Pack"

        Make a [sticker][link].

        ### Another feature

        [joodle:badge Pro]: #
        [joodle:media second]: # "A demonstration"

        See it in action.

        [link]: https://example.org/guide
        """

        for (onPad, artwork) in [(true, pad), (false, phone)] {
            let blocks = ChangelogArticleBlock.blocks(markdown: markdown, media: media, legacyURLs: [phone.url], onPad: onPad)
            #expect(blocks == [
                .markdown("### Stickers"), .media(artwork, alt: "The Sticker Pack"),
                .markdown("Make a [sticker](https://example.org/guide).\n\n### Another feature"), .badge("Pro"),
                .media(video, alt: "A demonstration"), .markdown("See it in action.")
            ])
        }
    }

    @Test func articleOmitsUnmatchedDeviceArtworkAndPreservesLegacyMedia() throws {
        let url = try #require(URL(string: "https://example.org/phone.webp"))
        let variant = ChangelogMedia.Variant(url: url, width: nil, height: nil)
        let markdown = "### Stickers\n\n[joodle:media pack]: #\n\nTry it."
        let media = [ChangelogMedia(id: "pack", iphone: variant, ipad: nil)]
        #expect(ChangelogArticleBlock.blocks(markdown: markdown, media: media, legacyURLs: [url], onPad: true)
                == [.markdown("### Stickers\n\nTry it.")])
        #expect(ChangelogArticleBlock.blocks(markdown: markdown, media: nil, legacyURLs: [url], onPad: true)
                == [.markdown("### Stickers\n\nTry it.")])
        let fenced = "~~~markdown\n[joodle:media pack]: #\n~~~"
        #expect(ChangelogArticleBlock.blocks(markdown: fenced, media: nil, legacyURLs: [url], onPad: true)
                == [.markdown(fenced), .media(variant, alt: "")])
    }

    @Test func indexCacheRoundTripsDeviceArtwork() throws {
        let data = Data(#"{"version":"2.14","date":"2026-12-19","headerImageURL":["https://example.org/phone.webp"],"media":[{"id":"pack","ipad":{"url":"https://example.org/pad.webp","width":2360,"height":1640}}]}"#.utf8)
        let row = try JSONDecoder().decode(ChangelogIndexEntry.self, from: data)
        let cached = try JSONEncoder().encode(row)
        let restored = try JSONDecoder().decode(ChangelogIndexEntry.self, from: cached)
        #expect(restored.media?.first?.ipad?.width == 2360)
        #expect(restored.media?.first?.iphone == nil)
        #expect(restored.headerImageURLs == ["https://example.org/phone.webp"])
    }

    @Test func articleReadsMediaFromDetailEvenWithOlderIndexMetadata() async throws {
        let directory = try makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let locale = "fr-CA"
        let online = service(directory: directory)
        let rows = try await online.fetchChangelogIndex(locale: locale)
        let row = try #require(rows.first)
        let entry = try await online.fetchArticle(for: row, locale: locale)
        #expect(entry.media?.first?.ipad?.url.absoluteString == "https://example.org/pad.webp")
        let refreshed = try await online.fetchChangelogIndex(forceRefresh: true, locale: locale)
        #expect(refreshed.first?.media == nil)

        let offline = service(directory: directory, offline: true)
        let cachedRows = await offline.getCachedIndex(locale: locale)
        let cachedRow = try #require(cachedRows?.first)
        #expect(cachedRow.media == nil)
        let saved = try await offline.fetchArticle(for: cachedRow, locale: locale)
        #expect(saved.markdownContent == entry.markdownContent)
        #expect(saved.media == entry.media)
        let fallback = try await offline.fetchArticle(for: cachedRow, forceRefresh: true, locale: locale)
        #expect(fallback == saved)
        for (onPad, filename) in [(false, "phone.webp"), (true, "pad.webp")] {
            let url = try #require(URL(string: "https://example.org/\(filename)"))
            let blocks = ChangelogArticleBlock.blocks(markdown: saved.markdownContent, media: saved.media,
                                                       legacyURLs: saved.headerImageURLs, onPad: onPad)
            #expect(blocks == [.markdown("Notes"), .media(.init(url: url, width: nil, height: nil), alt: "Pack")])
        }
        await #expect(throws: ChangelogServiceError.self) {
            try await offline.fetchArticle(for: cachedRow, locale: "en")
        }
    }

    private func service(directory: URL? = nil, internalDetailURL: String? = nil, appVersion: String = AppEnvironment.appVersion,
                         offline: Bool = false) -> RemoteChangelogService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = offline ? [OfflineChangelogProtocol.self] : [ChangelogProtocol.self]
        return RemoteChangelogService(session: URLSession(configuration: configuration),
                                      internalDetailURL: internalDetailURL, appVersion: appVersion, cacheDirectory: directory)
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

    @Test func releaseDateUsesViewLocale() throws {
        let row = ChangelogIndexEntry(version: "2.13", date: "2026-12-14", headerImageURLs: nil)
        let entry = ChangelogEntry(version: row.version, major: 2, minor: 13,
                                   date: try #require(row.parsedDate), markdownContent: "Notes")
        #expect(entry.displayDate(locale: Locale(identifier: "en_US")) == "December 14, 2026")
        #expect(entry.displayDate(locale: Locale(identifier: "ja")) == "2026年12月14日")
        #expect(entry.displayDate(locale: Locale(identifier: "fr")) == "14 décembre 2026")
        #expect(entry.displayDate(locale: Locale(identifier: "tr")) == "14 Aralık 2026")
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
        let offline = service(directory: directory, offline: true)
        #expect(try await offline.fetchChangelogDetail(version: "2.10.233", locale: "ja") == "Notes")
        #expect(try String(contentsOf: file, encoding: .utf8) == "Saved")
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

    @Test func playsVideosOnlyOnScreenInTheActiveApp() {
        let playback = ChangelogVideoPlayback()
        #expect(playback.isRunning(visible: true, reduceMotion: false, scenePhase: .active))
        #expect(!playback.isRunning(visible: false, reduceMotion: false, scenePhase: .active))
        #expect(!playback.isRunning(visible: true, reduceMotion: false, scenePhase: .inactive))
        #expect(!playback.isRunning(visible: true, reduceMotion: true, scenePhase: .active))
    }

    @Test func repeatsVideosUntilATapPausesThem() {
        var playback = ChangelogVideoPlayback()
        playback.reachEnd(reduceMotion: false)
        #expect(playback.plays(reduceMotion: false))
        playback.toggle(reduceMotion: false)
        playback.reachEnd(reduceMotion: false)
        #expect(!playback.plays(reduceMotion: false))
        playback.toggle(reduceMotion: false)
        #expect(playback.plays(reduceMotion: false))
    }

    @Test func playsVideosOnceAfterATapWithReduceMotion() {
        var playback = ChangelogVideoPlayback()
        playback.toggle(reduceMotion: true)
        #expect(playback.plays(reduceMotion: true))
        playback.reachEnd(reduceMotion: true)
        #expect(!playback.plays(reduceMotion: true))
    }
}
