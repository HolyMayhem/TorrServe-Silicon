import AppKit
import Foundation
import UniformTypeIdentifiers

extension LibraryViewModel {
    var playlistPlayerChoices: [ExternalPlayerChoice] {
        var choices = detectedPlayers.compactMap { player in
            return player.applicationURL == nil ? nil : player.choice
        }
        choices.append(.systemDefault)
        if !customPlayerPath.isEmpty {
            choices.append(.custom)
        }
        if let preferredIndex = choices.firstIndex(of: playerChoice) {
            choices.remove(at: preferredIndex)
            choices.insert(playerChoice, at: 0)
        }
        return choices
    }

    func playOfflineFile(_ url: URL) throws {
        try ExternalPlayerLauncher.open(url, using: playerChoice, customPlayerPath: customPlayerPath)
    }

    func play(
        file: NativeTorrentFile,
        language: AppLanguage
    ) {
        guard let torrent = selectedTorrent else { return }
        play(torrent: torrent, file: file, using: playerChoice, language: language)
    }

    func playFirstFile(
        in torrent: NativeTorrent,
        using choice: ExternalPlayerChoice? = nil,
        language: AppLanguage
    ) {
        guard let file = torrent.playableFiles.first else { return }
        play(torrent: torrent, file: file, using: choice ?? playerChoice, language: language)
    }

    @discardableResult
    func playSelectedFirstFile(language: AppLanguage) -> Bool {
        guard let torrent = selectedTorrent,
              !torrent.playableFiles.isEmpty else {
            return false
        }
        playFirstFile(in: torrent, language: language)
        return true
    }

    func play(
        torrent: NativeTorrent,
        file: NativeTorrentFile,
        using choice: ExternalPlayerChoice,
        language: AppLanguage
    ) {
        do {
            try launchPlayback(torrent: torrent, file: file, using: choice)
        } catch {
            presentPlaybackError(error, language: language)
        }
    }

    func openPlaylist(
        for torrent: NativeTorrent,
        from start: PlaybackPlaylist.Start,
        using choice: ExternalPlayerChoice,
        language: AppLanguage
    ) async {
        do {
            guard choice != .quickTime else {
                let message = language == .russian
                    ? "QuickTime не открывает плейлисты раздач. Выберите плеер с поддержкой M3U в меню над списком файлов."
                    : "QuickTime cannot open torrent playlists. Choose a player that supports M3U from the menu above the file list."
                throw AppError(message)
            }

            let viewedFileIDs: [Int]
            switch start {
            case .beginning:
                viewedFileIDs = []
            case .furthestViewed:
                viewedFileIDs = try await api.viewedFileIDs(torrentHash: torrent.hash)
            }
            let files = PlaybackPlaylist.files(in: torrent, viewedFileIDs: viewedFileIDs)
            guard let firstFile = files.first else { return }
            let entries = try files.map { file in
                let url = try playbackURL(torrent: torrent, file: file)
                return PlaybackPlaylist.Entry(title: file.displayName, url: url)
            }
            let playlistURL = try PlaybackPlaylist.write(entries)
            if entries.first?.url.isFileURL == false {
                preload(torrent: torrent, file: firstFile)
            }
            do {
                try ExternalPlayerLauncher.open(
                    playlistURL,
                    using: choice,
                    customPlayerPath: customPlayerPath,
                    onFailure: { [weak self] error in
                        try? FileManager.default.removeItem(at: playlistURL)
                        Task { @MainActor in
                            self?.presentPlaybackError(error, language: language)
                        }
                    }
                )
            } catch {
                try? FileManager.default.removeItem(at: playlistURL)
                throw error
            }
        } catch {
            presentPlaybackError(error, language: language)
        }
    }

    func launchPlayback(
        torrent: NativeTorrent,
        file: NativeTorrentFile,
        using choice: ExternalPlayerChoice
    ) throws {
        let url = try playbackURL(torrent: torrent, file: file)
        if !url.isFileURL {
            preload(torrent: torrent, file: file)
        }

        try ExternalPlayerLauncher.open(
            url,
            using: choice,
            customPlayerPath: customPlayerPath
        )
    }

    func playbackURL(torrent: NativeTorrent, file: NativeTorrentFile) throws -> URL {
        guard let streamURL = api.streamURL(torrent: torrent, file: file) else {
            throw URLError(.badURL)
        }

        let localURL = offlineDownloadManager.completedDestination(
            sourceURL: streamURL,
            expectedLength: file.length
        )
        return localURL ?? streamURL
    }

    private func preload(torrent: NativeTorrent, file: NativeTorrentFile) {
        Task {
            await api.beginPreloading(torrentHash: torrent.hash, fileID: file.id)
        }
    }

    private func presentPlaybackError(_ error: Error, language: AppLanguage) {
        alert = AppAlert(
            title: language == .russian ? "Не удалось открыть плеер" : "Could not open player",
            message: error.localizedDescription
        )
    }

    func setPlayer(
        _ choice: ExternalPlayerChoice,
        language: AppLanguage
    ) {
        if choice == .custom {
            chooseCustomPlayer(language: language)
            return
        }

        playerChoice = choice
        UserDefaults.standard.set(choice.rawValue, forKey: libraryPlayerKey)
        UserDefaults.standard.set(true, forKey: libraryPlayerSetupCompletedKey)
        showsPlayerSetup = false
        refreshDetectedPlayers()
        onPlayerChanged?(choice)
    }

    func dismissPlayerSetup() {
        UserDefaults.standard.set(true, forKey: libraryPlayerSetupCompletedKey)
        showsPlayerSetup = false
    }

    func download(_ choice: ExternalPlayerChoice) {
        guard let url = choice.downloadURL else { return }
        NSWorkspace.shared.open(url)
    }

    func copyStreamURL(for torrent: NativeTorrent) {
        guard
            let file = torrent.playableFiles.first,
            let url = api.streamURL(torrent: torrent, file: file)
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    func chooseCustomPlayer(language: AppLanguage) {
        let panel = NSOpenPanel()
        panel.title = language == .russian
            ? "Выберите медиаплеер"
            : "Choose media player"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        customPlayerPath = url.path
        playerChoice = .custom
        UserDefaults.standard.set(
            ExternalPlayerChoice.custom.rawValue,
            forKey: libraryPlayerKey
        )
        UserDefaults.standard.set(url.path, forKey: libraryCustomPlayerPathKey)
        UserDefaults.standard.set(true, forKey: libraryPlayerSetupCompletedKey)
        showsPlayerSetup = false
        onPlayerChanged?(.custom)
    }
}
