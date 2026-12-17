import AppKit
import Foundation

extension LibraryViewModel {
    var offlineMediaCatalog: [String: OfflineMediaInfo] {
        var result = [String: OfflineMediaInfo]()
        for (hash, metadata) in metadataByHash {
            guard !metadata.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            result[hash.lowercased()] = offlineMediaInfo(hash: hash, title: metadata.displayTitle, metadata: metadata, isSeries: metadata.mediaKind == .tv || metadata.season != nil)
        }
        for torrent in torrents { result[torrent.hash.lowercased()] = offlineMediaInfo(for: torrent) }
        return result
    }

    private func offlineMediaInfo(for torrent: NativeTorrent) -> OfflineMediaInfo {
        let metadata = metadata(for: torrent)
        let parsed = MediaNameParser().parse(torrent.displayTitle)
        let metadataTitle = metadata?.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isSeries = metadata?.mediaKind == .tv || parsed.kind == .tv
            || torrent.playableFiles.contains { MediaNameParser().parse($0.displayName).kind == .tv }
        return offlineMediaInfo(
            hash: torrent.hash,
            title: metadataTitle.isEmpty ? parsed.title : metadataTitle,
            metadata: metadata,
            isSeries: isSeries,
            fallbackPoster: torrent.poster
        )
    }

    private func offlineMediaInfo(hash: String, title: String, metadata: LibraryMetadata?, isSeries: Bool, fallbackPoster: String = "") -> OfflineMediaInfo {
        let kind = isSeries ? "tv" : "movie"
        let canonicalID: String
        if metadata?.mediaKind == (isSeries ? .tv : .movie),
           let provider = metadata?.metadataProvider, let id = metadata?.metadataProviderID, !id.isEmpty {
            canonicalID = "\(provider.rawValue):\(kind):\(id)"
        } else {
            canonicalID = "torrent:\(hash.lowercased())"
        }
        let metadataPoster = metadata?.posterURL ?? ""
        let poster = metadataPoster.isEmpty ? fallbackPoster : metadataPoster
        return OfflineMediaInfo(id: canonicalID, title: title, posterURL: poster.isEmpty ? nil : poster, isSeries: isSeries, torrentHash: hash.lowercased())
    }

    func offlineDownloadProgress(in torrent: NativeTorrent) -> OfflineDownloadProgress? {
        guard let request = offlineDownloadManager.currentRequest,
              torrent.allFiles.contains(where: {
                  api.streamURL(torrent: torrent, file: $0) == request.sourceURL
                      && $0.length == request.expectedLength
              }) else { return nil }
        switch offlineDownloadManager.state {
        case .downloading(let progress), .pausing(let progress): return progress
        case .resuming(let checkpoint), .paused(let checkpoint): return checkpoint.progress
        case .cancelling(let progress): return progress
        default: return nil
        }
    }

    func offlineDownloadFile(in torrent: NativeTorrent) -> NativeTorrentFile? {
        if let currentSourceURL = offlineDownloadManager.currentRequest?.sourceURL,
           let currentFile = torrent.allFiles.first(where: { file in
               api.streamURL(torrent: torrent, file: file) == currentSourceURL
           }) {
            return currentFile
        }

        return torrent.allFiles.first { file in
            guard let sourceURL = api.streamURL(torrent: torrent, file: file) else {
                return false
            }
            return offlineDownloadManager.queuedRequest(
                sourceURL: sourceURL,
                expectedLength: file.length
            ) != nil
        }
    }

    func offlineDownloadedFile(in torrent: NativeTorrent) -> NativeTorrentFile? {
        guard hasCompletedOfflineDownloads else { return nil }
        return torrent.playableFiles.first { file in
            guard let sourceURL = api.streamURL(torrent: torrent, file: file) else {
                return false
            }
            return offlineDownloadManager.completedDestination(
                sourceURL: sourceURL,
                expectedLength: file.length
            ) != nil
        }
    }

    func isTorrentDownloaded(_ torrent: NativeTorrent) -> Bool {
        offlineDownloadedFile(in: torrent) != nil
    }

    func downloadFirstPlayableFile(
        in torrent: NativeTorrent,
        language: AppLanguage
    ) {
        guard let file = torrent.playableFiles.first else { return }
        downloadOffline(
            torrent: torrent,
            file: file,
            language: language
        )
    }

    func offlineDownloadIsUnavailable(for torrent: NativeTorrent) -> Bool {
        offlineDownloadFile(in: torrent) != nil
    }

    func offlineDownloadState(
        torrent: NativeTorrent,
        file: NativeTorrentFile
    ) -> OfflineDownloadState? {
        if offlineDownloadMatches(torrent: torrent, file: file) {
            if let sourceURL = api.streamURL(torrent: torrent, file: file),
               let queuedRequest = offlineDownloadManager.queuedRequest(
                sourceURL: sourceURL,
                expectedLength: file.length
               ) {
                return .queued(queuedRequest)
            }
            if case .completed = offlineDownloadManager.state {
                guard let sourceURL = api.streamURL(torrent: torrent, file: file),
                      let destinationURL = offlineDownloadManager.completedDestination(
                        sourceURL: sourceURL,
                        expectedLength: file.length
                      ) else {
                    return nil
                }
                return .completed(destinationURL)
            }
            return offlineDownloadManager.state
        }
        guard hasCompletedOfflineDownloads,
              let sourceURL = api.streamURL(torrent: torrent, file: file),
              let destinationURL = offlineDownloadManager.completedDestination(
                sourceURL: sourceURL,
                expectedLength: file.length
              ) else {
            return nil
        }
        return .completed(destinationURL)
    }

    private var hasCompletedOfflineDownloads: Bool {
        if case .completed = offlineDownloadManager.state { return true }
        return !offlineDownloadManager.completedDownloads.isEmpty
    }

    func offlineDownloadIsUnavailable(
        torrent: NativeTorrent,
        file: NativeTorrentFile
    ) -> Bool {
        offlineDownloadMatches(torrent: torrent, file: file)
    }

    func downloadOffline(
        torrent: NativeTorrent,
        file: NativeTorrentFile,
        language: AppLanguage
    ) {
        do {
            let destinationURL = try offlineDownloadManager.destinationURL(
                for: file.displayName
            )
            startOfflineDownload(
                torrent: torrent,
                file: file,
                destinationURL: destinationURL,
                language: language
            )
        } catch {
            showOfflineDownloadError(
                language: language,
                message: error.localizedDescription
            )
        }
    }

    @discardableResult
    func startOfflineDownload(
        torrent: NativeTorrent,
        file: NativeTorrentFile,
        destinationURL: URL,
        language: AppLanguage
    ) -> Bool {
        guard let sourceURL = api.streamURL(torrent: torrent, file: file) else {
            showOfflineDownloadError(
                language: language,
                message: language == .russian
                    ? "TorrServer не смог сформировать адрес файла."
                    : "TorrServer could not create the file URL."
            )
            return false
        }

        do {
            try offlineDownloadManager.enqueue(OfflineDownloadRequest(
                sourceURL: sourceURL,
                destinationURL: destinationURL,
                expectedLength: file.length,
                media: offlineMediaInfo(for: torrent)
            ))
            return true
        } catch {
            showOfflineDownloadError(
                language: language,
                message: error.localizedDescription
            )
            return false
        }
    }

    func pauseOfflineDownload() {
        offlineDownloadManager.pause()
    }

    func resumeOfflineDownload(language: AppLanguage) {
        do {
            try offlineDownloadManager.resume()
        } catch {
            showOfflineDownloadError(
                language: language,
                message: error.localizedDescription
            )
        }
    }

    func retryOfflineDownload(language: AppLanguage) {
        guard let request = offlineDownloadManager.currentRequest else { return }
        do {
            try offlineDownloadManager.start(request)
        } catch {
            showOfflineDownloadError(
                language: language,
                message: error.localizedDescription
            )
        }
    }

    func cancelOfflineDownload() {
        offlineDownloadManager.cancel()
    }

    func cancelOfflineDownload(
        torrent: NativeTorrent,
        file: NativeTorrentFile,
        language: AppLanguage
    ) {
        guard let sourceURL = api.streamURL(torrent: torrent, file: file) else {
            return
        }
        do {
            try offlineDownloadManager.cancel(
                sourceURL: sourceURL,
                expectedLength: file.length
            )
        } catch {
            alert = AppAlert(
                title: language == .russian
                    ? "Не удалось отменить загрузку"
                    : "Could Not Cancel Download",
                message: error.localizedDescription
            )
        }
    }

    func revealOfflineDownload() {
        guard case .completed(let url) = offlineDownloadManager.state else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealOfflineDownload(
        torrent: NativeTorrent,
        file: NativeTorrentFile
    ) {
        guard let sourceURL = api.streamURL(torrent: torrent, file: file),
              let destinationURL = offlineDownloadManager.completedDestination(
                sourceURL: sourceURL,
                expectedLength: file.length
              ) else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([destinationURL])
    }

    func deleteOfflineDownload(
        torrent: NativeTorrent,
        file: NativeTorrentFile,
        language: AppLanguage
    ) {
        guard let sourceURL = api.streamURL(torrent: torrent, file: file) else {
            return
        }

        do {
            try offlineDownloadManager.moveCompletedDownloadToTrash(
                sourceURL: sourceURL,
                expectedLength: file.length
            )
        } catch {
            alert = AppAlert(
                title: language == .russian
                    ? "Не удалось удалить файл"
                    : "Could Not Delete File",
                message: error.localizedDescription
            )
        }
    }

    private func offlineDownloadMatches(
        torrent: NativeTorrent,
        file: NativeTorrentFile
    ) -> Bool {
        guard offlineDownloadManager.currentRequest != nil || !offlineDownloadManager.queuedRequests.isEmpty,
              let sourceURL = api.streamURL(torrent: torrent, file: file) else {
            return false
        }
        return offlineDownloadManager.containsRequest(
            sourceURL: sourceURL,
            expectedLength: file.length
        )
    }

    private func showOfflineDownloadError(
        language: AppLanguage,
        message: String
    ) {
        alert = AppAlert(
            title: language == .russian
                ? "Не удалось скачать файл"
                : "Could Not Download File",
            message: message
        )
    }
}
