//
//  ChangelogDetailView.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import AVFoundation
import Combine
import MarkdownUI
import SwiftUI

struct ChangelogDetailView: View {
    @Environment(\.locale) private var locale
    let entry: ChangelogEntry

    private var article: [ChangelogArticleBlock] {
        ChangelogArticleBlock.blocks(
            markdown: entry.markdownContent,
            media: entry.media,
            legacyURLs: entry.headerImageURLs,
            onPad: UIDevice.current.userInterfaceIdiom == .pad
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        releaseVersion
                        releaseDate
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        releaseVersion
                        releaseDate
                    }
                }
                ForEach(Array(article.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case let .markdown(markdown):
                        Markdown(markdown)
                            .markdownTheme(.changelog)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case let .badge(title):
                        ChangelogBadge(title: Text(verbatim: title))
                    case let .media(variant, alt):
                        ChangelogMediaView(variant: variant, alt: alt)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 40)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
        }
        .background(Color.appBackground)
        .onAppear {
            AnalyticsManager.shared.trackChangelogViewed(version: entry.version)
        }
    }

    private var releaseVersion: some View {
        ChangelogBadge(title: Text("VERSION \(entry.displayVersion)"))
    }

    private var releaseDate: some View {
        Text(entry.displayDate(locale: locale))
            .font(.appFootnote(weight: .medium))
            .foregroundStyle(.secondary)
    }
}

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let entry: ChangelogEntry

    var body: some View {
        NavigationStack {
            ChangelogDetailView(entry: entry)
                .navigationTitle("What's New")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
    }
}

private struct ChangelogBadge: View {
    var title: Text

    var body: some View {
        title
            .font(.appCaption(weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.appAccent.opacity(0.14), in: Capsule())
    }
}

private struct ChangelogMediaView: View {
    let variant: ChangelogMedia.Variant
    let alt: String

    private var aspectRatio: CGFloat? {
        guard let width = variant.width, let height = variant.height, width > 0, height > 0 else {
            return nil
        }
        return CGFloat(width) / CGFloat(height)
    }

    private var isVideo: Bool {
        ["mp4", "mov", "m4v"].contains(variant.url.pathExtension.lowercased())
    }

    var body: some View {
        let maxHeight: CGFloat = 330
        let ratio = aspectRatio ?? 9.0 / 16
        return Group {
            if isVideo {
                ChangelogVideoView(url: variant.url, alt: alt)
            } else {
                AnimatedImageView(url: variant.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: 14))
                    .accessibilityLabel(Text(verbatim: alt))
                    .accessibilityHidden(alt.isEmpty)
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .frame(maxWidth: maxHeight * ratio)
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Color.appAccent.opacity(0.08), in: .rect(cornerRadius: 24))
    }
}

/// Decides when a video in the notes plays: by itself, or with Reduce Motion only once after a tap.
struct ChangelogVideoPlayback {
    /// If `true`, the reader tapped to play; if `false`, to pause. `nil` follows Reduce Motion.
    private(set) var choice: Bool?

    func plays(reduceMotion: Bool) -> Bool { choice ?? !reduceMotion }

    func isRunning(visible: Bool, reduceMotion: Bool, scenePhase: ScenePhase) -> Bool {
        visible && plays(reduceMotion: reduceMotion) && scenePhase == .active
    }

    mutating func toggle(reduceMotion: Bool) { choice = !plays(reduceMotion: reduceMotion) }

    mutating func reachEnd(reduceMotion: Bool) {
        if reduceMotion { choice = nil }
    }
}

private struct ChangelogVideoView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var appeared = false
    @State private var inViewport = false
    @State private var playback = ChangelogVideoPlayback()
    let url: URL
    let alt: String

    private var plays: Bool { playback.plays(reduceMotion: reduceMotion) }
    private var running: Bool {
        player != nil
            && playback.isRunning(visible: appeared && inViewport, reduceMotion: reduceMotion, scenePhase: scenePhase)
    }

    var body: some View {
        Group {
            if failed {
                Image(systemName: "video.slash.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Text(verbatim: alt))
                    .accessibilityHidden(alt.isEmpty)
            } else {
                video
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            guard let viewport = proxy.bounds(of: .scrollView) else { return true }
            let shown = viewport.intersection(CGRect(origin: .zero, size: proxy.size))
            return shown.height > proxy.size.height / 2
        } action: { inViewport = $0 }
        .task {
            if player == nil {
                // Some release videos have a sound track. The ambient category lets the reader's music play on.
                try? AVAudioSession.sharedInstance().setCategory(.ambient)
                let player = AVPlayer(url: url)
                player.isMuted = true
                player.allowsExternalPlayback = false
                player.preventsDisplaySleepDuringVideoPlayback = false
                self.player = player
            }
            guard let item = player?.currentItem else { return }
            for await status in item.publisher(for: \.status, options: [.initial, .new]).values {
                if status == .failed {
                    failed = true
                    break
                }
            }
        }
        .onChange(of: running) { _, running in
            if running { player?.play() } else { player?.pause() }
        }
        .onChange(of: reduceMotion) {
            if !plays { player?.seek(to: .zero) }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
                .receive(on: DispatchQueue.main)
        ) { note in
            guard let player, note.object as? AVPlayerItem === player.currentItem else { return }
            player.seek(to: .zero)
            playback.reachEnd(reduceMotion: reduceMotion)
            if running { player.play() }
        }
        .onAppear { appeared = true }
        .onDisappear {
            appeared = false
            player?.pause()
        }
    }

    private var video: some View {
        let action = plays ? Text("Pause video") : Text("Play video")
        return Button {
            playback.toggle(reduceMotion: reduceMotion)
        } label: {
            PlayerLayerView(player: player)
                .overlay {
                    if !plays {
                        Image(systemName: "play.fill")
                            .font(.title2)
                            .foregroundStyle(.black)
                            .frame(width: 56, height: 56)
                            .background(.white.opacity(0.92), in: .circle)
                    }
                }
                .contentShape(.rect)
                .clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(alt.isEmpty ? action : Text(verbatim: alt))
        .accessibilityHint(alt.isEmpty ? Text(verbatim: "") : action)
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> LayerView { LayerView() }

    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer?.player = player
    }

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    }
}

private extension Theme {
    static let changelog = Theme.docC
        .text {
            FontFamily(.system(.rounded))
        }
        .heading1 { heading($0, size: 2, top: 1.25) }
        .heading2 { heading($0, size: 1.8, top: 1.25) }
        .heading3 { heading($0, size: 1.65, top: 0.95) }
        .heading4 { heading($0, size: 1.25, top: 0.9) }
        .heading5 { heading($0, size: 1.1, top: 0.8) }
        .heading6 { heading($0, size: 1, top: 0.8) }
        .paragraph { configuration in
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .relativeLineSpacing(.em(0.26))
                .markdownMargin(top: .zero, bottom: .em(0.85))
        }
        .image { configuration in
            configuration.label
                .clipShape(.rect(cornerRadius: 16))
                .markdownMargin(top: .em(0.4), bottom: .em(0.7))
        }

    static func heading(_ configuration: BlockConfiguration, size: CGFloat, top: CGFloat) -> some View {
        configuration.label
            .markdownTextStyle {
                FontSize(.em(size))
                FontWeight(.bold)
            }
            .markdownMargin(top: .em(top), bottom: .em(0.35))
            .accessibilityAddTraits(.isHeader)
    }
}
