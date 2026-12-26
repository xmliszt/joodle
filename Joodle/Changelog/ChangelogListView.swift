//
//  ChangelogListView.swift
//  Joodle
//
//  Created by Claude on 2025.
//

import SwiftUI

/// A list view showing all past changelogs, accessible from Settings
struct ChangelogListView: View {
    @StateObject private var viewModel = ChangelogViewModel()

    @State private var retryCount = 0

    /// Check if the current app version is outdated compared to the latest changelog
    private var isAppOutdated: Bool {
        guard let latestVersion = viewModel.latestEntry?.version else {
            return false
        }
        let currentVersion = AppEnvironment.fullVersionString
        return VersionComparator.isOlderRelease(currentVersion, latestVersion)
    }

    /// The latest available version string for display
    private var latestVersionDisplay: String? {
        viewModel.latestEntry?.displayVersion
    }

    var body: some View {
        ZStack {
            if viewModel.isLoadingIndex && viewModel.changelogIndex.isEmpty {
                // Initial loading state
                ProgressView("Loading changelogs...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.indexFailed && viewModel.changelogIndex.isEmpty {
                ChangelogFailureView { retryCount += 1 }
            } else if viewModel.changelogIndex.isEmpty {
                // Empty state
                ContentUnavailableView(
                    "No Changelogs",
                    systemImage: "doc.text",
                    description: Text("Check back later for updates.")
                )
            } else {
                // Changelog list
                List {
                    // Update available banner
                    if isAppOutdated {
                        Section {
                            UpdateAvailableBanner(latestVersion: latestVersionDisplay)
                        }
                    }

                    Section {
                        ForEach(viewModel.changelogIndex) { indexEntry in
                            NavigationLink {
                                ChangelogDetailLoadingView(
                                    indexEntry: indexEntry,
                                    viewModel: viewModel
                                )
                                .scrollsBelowTitleBesideSensorBar()
                                .navigationTitle("Version \(indexEntry.displayVersion)")
                                .navigationBarTitleDisplayMode(.inline)
                            } label: {
                                ChangelogRowView(
                                    indexEntry: indexEntry,
                                    isCurrentVersion: VersionComparator.isSameRelease(
                                        indexEntry.version,
                                        AppEnvironment.fullVersionString
                                    )
                                )
                            }
                        }
                    }
                }
                .refreshable {
                    await viewModel.fetchChangelogIndex(forceRefresh: true)
                }
                .sensorBarListMargin()
            }
        }
        .navigationTitle("What's New")
        .navigationBarTitleDisplayMode(.inline)
        .postHogScreenView("Changelog")
        .task(id: retryCount) {
            await viewModel.fetchChangelogIndex(forceRefresh: retryCount > 0)
        }
    }
}

// MARK: - Update Available Banner

private struct UpdateAvailableBanner: View {
    let latestVersion: String?

    private let appStoreURL = URL(string: "https://apps.apple.com/sg/app/joodle-journaling-with-doodle/id6756204776")!

    var body: some View {
        Button {
            UIApplication.shared.open(appStoreURL)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.appTitle2())
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Download New Version")
                        .font(.appHeadline())
                        .foregroundStyle(.white)

                    if let version = latestVersion {
                        Text("Version \(version) is now available")
                            .font(.appSubheadline())
                            .foregroundStyle(.white.opacity(0.9))
                    } else {
                        Text("A new version is available")
                            .font(.appSubheadline())
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.appBody(weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding()
            .background(
                LinearGradient(
                    colors: [.appAccent, .appAccent.opacity(0.8)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .listRowBackground(Color.clear)
    }
}

// MARK: - Changelog Row View

private struct ChangelogRowView: View {
    let indexEntry: ChangelogIndexEntry
    let isCurrentVersion: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Version \(indexEntry.displayVersion)")
                    .font(.appHeadline())

                if let date = indexEntry.parsedDate {
                  Text(date, style: .date)
                        .font(.appSubheadline())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            Spacer()

            // Show "Current" badge if this is the running app version
            if isCurrentVersion {
                Text("Current")
                    .font(.appCaption())
                    .fontWeight(.medium)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.appAccent.opacity(0.2))
                    .foregroundStyle(.appAccent)
                    .clipShape(Capsule())
            }
        }
    }
}

// MARK: - Changelog Detail Loading View

/// Wrapper view that handles loading the full changelog detail
private struct ChangelogDetailLoadingView: View {
    let indexEntry: ChangelogIndexEntry
    @ObservedObject var viewModel: ChangelogViewModel

    @State private var result: Result<ChangelogEntry, ChangelogLoadFailure>?
    @State private var retryCount = 0

    var body: some View {
        ZStack {
            switch result {
            case nil:
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .success(let entry):
                ChangelogDetailView(entry: entry)
            case .failure(let failure):
                ChangelogFailureView(failure: failure) { retryCount += 1 }
            }
        }
        .task(id: retryCount) {
            result = nil
            do {
                let entry = try await viewModel.fetchChangelogDetail(for: indexEntry, forceRefresh: retryCount > 0)
                if !Task.isCancelled { result = .success(entry) }
            } catch {
                if !Task.isCancelled { result = .failure(ChangelogLoadFailure(error)) }
            }
        }
    }
}

enum ChangelogLoadFailure: Error {
    case missing
    case unreadable
    case unavailable

    init(_ error: Error) {
        switch error {
        case ChangelogServiceError.notFound: self = .missing
        case ChangelogServiceError.decodingError: self = .unreadable
        default: self = .unavailable
        }
    }
}

private struct ChangelogFailureView: View {
    var failure: ChangelogLoadFailure = .unavailable
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            if failure == .missing {
                Label("Not Found", systemImage: "doc.text")
            } else {
                Label("Failed to Load", systemImage: "exclamationmark.triangle")
            }
        } description: {
            switch failure {
            case .missing: Text("Changelog content is unavailable.")
            case .unreadable: Text("The changelog is empty or unreadable.")
            case .unavailable: Text("Could not load changelog content.")
            }
        } actions: {
            Button("Retry", action: retry)
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
    }
}

#Preview {
    NavigationStack {
        ChangelogListView()
    }
}
