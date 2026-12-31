import AppKit
import SwiftUI

struct TorrentDetailView: View {
    let torrent: NativeTorrent
    @ObservedObject var model: LibraryViewModel
    @ObservedObject var offlineDownloadManager: OfflineDownloadManager
    let metadata: LibraryMetadata?
    let language: AppLanguage
    let translationMode: OverviewTranslationMode
    let contentInset: CGFloat

    private var texts: LibraryTexts {
        LibraryTexts(language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                poster

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(metadata?.displayTitle ?? torrent.displayTitle)
                                .font(.system(size: 18, weight: .semibold, design: .rounded))
                                .lineLimit(3)

                            if let originalTitle = metadata?.originalTitle,
                               !originalTitle.isEmpty,
                               originalTitle != metadata?.displayTitle {
                                Text(originalTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            if let metadata {
                                Text(metadataFacts(metadata).joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                if !metadata.genres.isEmpty {
                                    Text(metadata.genres.joined(separator: " · "))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            } else if !torrent.category.isEmpty {
                                Text(torrent.category)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 4)

                        Menu {
                            ForEach(ExternalPlayerChoice.allCases) { choice in
                                Button {
                                    model.setPlayer(choice, language: language)
                                } label: {
                                    if model.playerChoice == choice {
                                        Label(
                                            choice.title(language: language),
                                            systemImage: "checkmark"
                                        )
                                    } else {
                                        Text(choice.title(language: language))
                                    }
                                }
                            }
                        } label: {
                            Label(
                                model.playerChoice.title(language: language),
                                systemImage: "play.rectangle"
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        Button {
                            model.requestRemovalOfSelection()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .help(texts.remove)
                    }

                    if model.resolvingMetadataHashes.contains(torrent.hash.lowercased()) {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(texts.metadataProviderLoading)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    if let summary = metadata?.summary, !summary.isEmpty {
                        LocalizedOverviewText(
                            sourceText: summary,
                            provider: metadata?.metadataProvider,
                            mediaID: metadata?.metadataProviderID,
                            language: language,
                            translationMode: translationMode,
                            lineLimit: 3,
                            expandedMaximumHeight: 180
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, contentInset)

            statistics
                .padding(.horizontal, contentInset)

            if let progress = offlineDownloadProgress {
                VStack(spacing: 4) {
                    HStack {
                        Text(texts.downloadForOfflineViewing)
                        Spacer()
                        Text(
                            progress.fractionCompleted,
                            format: .percent.precision(.fractionLength(0))
                        )
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    ProgressView(value: progress.fractionCompleted)
                        .tint(.blue)
                }
                .padding(.horizontal, contentInset)
            }

            Divider()
                .padding(.horizontal, contentInset)

            filesSection
        }
    }

    private var filesSection: some View {
        VStack(spacing: 6) {
            filesHeader
                .padding(.horizontal, contentInset)
            if torrent.allFiles.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(texts.metadataLoading)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AppFadingScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(torrent.allFiles, id: \.stableID) { file in
                            TorrentFileRow(
                                file: file,
                                texts: texts,
                                offlineState: model.offlineDownloadState(
                                    torrent: torrent,
                                    file: file
                                ),
                                offlineDownloadDisabled: model.offlineDownloadIsUnavailable(
                                    torrent: torrent,
                                    file: file
                                ),
                                play: {
                                    model.play(file: file, language: language)
                                },
                                download: {
                                    model.downloadOffline(
                                        torrent: torrent,
                                        file: file,
                                        language: language
                                    )
                                },
                                pauseDownload: model.pauseOfflineDownload,
                                resumeDownload: {
                                    model.resumeOfflineDownload(language: language)
                                },
                                retryDownload: {
                                    model.retryOfflineDownload(language: language)
                                },
                                cancelDownload: {
                                    model.cancelOfflineDownload(
                                        torrent: torrent,
                                        file: file,
                                        language: language
                                    )
                                },
                                deleteDownload: {
                                    model.deleteOfflineDownload(
                                        torrent: torrent,
                                        file: file,
                                        language: language
                                    )
                                }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, contentInset)
                    .padding(.trailing, 4)
                }
            }
        }
    }

    private var filesHeader: some View {
        HStack {
            Label(texts.files, systemImage: "list.bullet.rectangle")
                .font(.headline)
            Spacer()
            if torrent.playableFiles.count > 1 {
                ForEach(PlaybackPlaylist.Start.allCases, id: \.self) { start in
                    Button {
                        let choice = model.playerChoice
                        Task {
                            await model.openPlaylist(
                                for: torrent,
                                from: start,
                                using: choice,
                                language: language
                            )
                        }
                    } label: {
                        Label(start.title(language: language), systemImage: start.systemImage)
                            .lineLimit(1)
                    }
                    .controlSize(.small)
                    .help(start.help(language: language))
                }
            }
        }
    }

    @ViewBuilder
    private var poster: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let posterValue = metadata?.posterURL ?? ""

        if let url = URL(string: posterValue), !posterValue.isEmpty {
            CachedRemoteImage(url: url, contentMode: .fill, placeholderSystemImage: "film")
                .frame(width: 72, height: 96)
                .clipShape(shape)
                .posterQuickLook(
                    url: url,
                    title: metadata?.displayTitle ?? torrent.displayTitle
                )
        } else {
            posterPlaceholder
                .frame(width: 72, height: 96)
                .clipShape(shape)
        }
    }

    private var posterPlaceholder: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            Image(systemName: "film")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
        }
    }

    private var statistics: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                transferStatistics
                metadataStatusBadge.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                torrentStatus.fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    transferStatistics
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    metadataStatusBadge
                    Spacer(minLength: 0)
                    torrentStatus
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transferStatistics: some View {
        HStack(spacing: 8) {
            statBadge(
                "\(texts.seeds) \(torrent.connectedSeeders)",
                systemImage: "arrow.up.circle.fill"
            )
            statBadge(
                "\(texts.peers) \(max(torrent.activePeers, torrent.totalPeers))",
                systemImage: "person.2.fill"
            )
            statBadge(
                LibraryFormat.speed(torrent.downloadSpeed),
                systemImage: "arrow.down.circle.fill"
            )
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var torrentStatus: some View {
        Text(texts.status(for: torrent))
            .font(.caption)
            .foregroundStyle(torrent.isActive ? Color.green : .secondary)
            .lineLimit(1)
    }

    private var offlineDownloadProgress: OfflineDownloadProgress? {
        model.offlineDownloadProgress(in: torrent)
    }

    private func metadataFacts(_ metadata: LibraryMetadata) -> [String] {
        var values: [String] = []
        if let kind = metadata.mediaKind {
            values.append(kind == .movie
                ? (language == .russian ? "Фильм" : "Movie")
                : (language == .russian ? "Сериал" : "TV"))
        }
        if let releaseDate = metadata.releaseDate, !releaseDate.isEmpty {
            values.append(releaseDate)
        }
        if let season = metadata.season {
            if let episode = metadata.episode {
                values.append(String(format: "S%02dE%02d", season, episode))
            } else {
                values.append(String(format: "S%02d", season))
            }
        }
        if let runtime = metadata.runtimeMinutes, runtime > 0 {
            values.append(language == .russian ? "\(runtime) мин" : "\(runtime) min")
        }
        if let rating = metadata.rating, rating > 0 {
            values.append("★ \(String(format: "%.1f", rating))")
        }
        return values
    }

    private func statBadge(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption)
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
    }

    @ViewBuilder
    private var metadataStatusBadge: some View {
        let hash = torrent.hash.lowercased()

        if model.resolvingMetadataHashes.contains(hash) {
            Label(
                "\(texts.metadataIndicator): \(texts.metadataIndicatorLoading)",
                systemImage: "hourglass"
            )
            .foregroundStyle(.orange)
            .help(texts.metadataIndicatorLoadingHint)
            .metadataBadgeStyle()
        } else if let source = metadataSourceName {
            Label(
                "\(texts.metadataIndicator): \(source)",
                systemImage: "checkmark.seal.fill"
            )
            .foregroundStyle(.green)
            .help(texts.metadataIndicatorLoadedHint(source))
            .metadataBadgeStyle()
        } else {
            Label(
                "\(texts.metadataIndicator): \(texts.metadataIndicatorMissing)",
                systemImage: "questionmark.circle"
            )
            .foregroundStyle(.secondary)
            .help(texts.metadataIndicatorMissingHint)
            .metadataBadgeStyle()
        }
    }

    private var metadataSourceName: String? {
        metadata?.metadataProvider?.displayName
    }
}

extension View {
    func metadataBadgeStyle() -> some View {
        font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
    }
}

struct TorrentFileRow: View {
    @State private var showsDeleteConfirmation = false

    let file: NativeTorrentFile
    let texts: LibraryTexts
    let offlineState: OfflineDownloadState?
    let offlineDownloadDisabled: Bool
    let play: () -> Void
    let download: () -> Void
    let pauseDownload: () -> Void
    let resumeDownload: () -> Void
    let retryDownload: () -> Void
    let cancelDownload: () -> Void
    let deleteDownload: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: file.isPlayable ? "play.rectangle" : "doc")
                .foregroundStyle(file.isPlayable ? Color.accentColor : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(file.displayName)
                Text(LibraryFormat.fileSize(file.length))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if file.isPlayable {
                HStack(spacing: 7) {
                    offlineDownloadControl

                    Button(action: play) {
                        if usesCompactWatchButton {
                            Image(systemName: "play.fill")
                                .frame(width: 12)
                        } else {
                            Label(texts.watch, systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.green)
                    .help(texts.watch)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Color.secondary.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .alert(
            texts.deleteDownloadedFileQuestion,
            isPresented: $showsDeleteConfirmation
        ) {
            Button(texts.cancel, role: .cancel) {}
            Button(texts.deleteDownloadedFile, role: .destructive) {
                deleteDownload()
            }
        } message: {
            Text(texts.deleteDownloadedFileHint(file.displayName))
        }
    }

    @ViewBuilder
    private var offlineDownloadControl: some View {
        if let offlineState {
            switch offlineState {
            case .idle, .cancelled:
                downloadButton
            case .queued:
                activityLabel(texts.queuedDownload)
                cancelButton
            case .preparing:
                activityLabel(texts.preparingDownload)
                cancelButton
            case .resuming(let checkpoint):
                downloadProgress(checkpoint.progress)
                activityLabel(texts.preparingDownload)
                cancelButton
            case .downloading(let progress):
                downloadProgress(progress)
                iconButton(
                    systemImage: "pause.fill",
                    help: texts.pauseDownload,
                    action: pauseDownload
                )
                cancelButton
            case .pausing(let progress):
                downloadProgress(progress)
                activityLabel(texts.pausingDownload)
                cancelButton
            case .paused(let checkpoint):
                downloadProgress(checkpoint.progress)
                iconButton(
                    systemImage: "play.fill",
                    help: texts.resumeDownload,
                    action: resumeDownload
                )
                cancelButton
            case .cancelling(let progress):
                if let progress {
                    downloadProgress(progress)
                }
                activityLabel(texts.cancellingDownload)
            case .completed:
                Button {
                    showsDeleteConfirmation = true
                } label: {
                    Label(texts.deleteDownloadedFile, systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.gray)
                .help(texts.deleteDownloadedFile)
            case .failed(let failure, let checkpoint):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(failure.localizedDescription)
                if checkpoint != nil {
                    iconButton(
                        systemImage: "play.fill",
                        help: texts.resumeDownload,
                        action: resumeDownload
                    )
                } else {
                    Button(action: retryDownload) {
                        Label(texts.retryDownload, systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                cancelButton
            }
        } else {
            downloadButton
        }
    }

    private var downloadButton: some View {
        Button(action: download) {
            Image(systemName: "arrow.down.to.line")
                .frame(width: 12)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(offlineDownloadDisabled)
        .help(texts.downloadOffline)
    }

    private var usesCompactWatchButton: Bool {
        guard let offlineState else { return false }
        switch offlineState {
        case .queued, .preparing, .resuming, .downloading, .pausing,
             .paused, .cancelling, .failed:
            return true
        case .idle, .completed, .cancelled:
            return false
        }
    }

    private var cancelButton: some View {
        iconButton(
            systemImage: "xmark",
            help: texts.cancelDownload,
            action: cancelDownload
        )
    }

    private func downloadProgress(_ progress: OfflineDownloadProgress) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            ProgressView(value: progress.fractionCompleted)
                .frame(width: 72)
            Text(progress.fractionCompleted, format: .percent.precision(.fractionLength(0)))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func activityLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            ProgressView()
                .controlSize(.mini)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func iconButton(
        systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 12)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(help)
    }
}
