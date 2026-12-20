import Foundation

enum PlaybackPlaylist {
    enum Start: CaseIterable {
        case beginning
        case furthestViewed

        func title(language: AppLanguage) -> String {
            switch self {
            case .beginning:
                return language == .russian ? "Полный плейлист" : "Full Playlist"
            case .furthestViewed:
                return language == .russian ? "С дальней отметки" : "From Furthest Viewed"
            }
        }

        func help(language: AppLanguage) -> String {
            switch self {
            case .beginning:
                return title(language: language)
            case .furthestViewed:
                return language == .russian
                    ? "Начать с последнего по порядку файла, отмеченного в MatriX"
                    : "Start at the furthest file marked as viewed in MatriX"
            }
        }

        var systemImage: String {
            switch self {
            case .beginning: return "list.bullet.rectangle"
            case .furthestViewed: return "play.square.stack"
            }
        }
    }

    static func files(in torrent: NativeTorrent, viewedFileIDs: [Int]) -> ArraySlice<NativeTorrentFile> {
        let files = torrent.playableFiles
        let viewed = Set(viewedFileIDs)
        // MatriX stores file indices and timecodes, without viewing timestamps.
        guard let startIndex = files.lastIndex(where: { viewed.contains($0.id) }) else {
            return files[...]
        }
        return files[startIndex...]
    }

    struct Entry {
        let title: String
        let url: URL
    }

    private static var playlistDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("TorrServePlaylists", isDirectory: true)
    }

    static func pruneExpired(in directory: URL = playlistDirectory, now: Date = Date()) {
        let manager = FileManager.default
        let cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)
        guard let urls = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
        ) else { return }
        for url in urls where url.pathExtension == "m3u8" &&
            UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff else { continue }
            try? manager.removeItem(at: url)
        }
    }

    static func write(_ entries: [Entry], in directory: URL = playlistDirectory) throws -> URL {
        var contents = "#EXTM3U\n"
        for entry in entries {
            let title = entry.title.components(separatedBy: .newlines).joined(separator: " ")
            contents += "#EXTINF:-1,\(title)\n\(entry.url.absoluteString)\n"
        }

        let manager = FileManager.default
        try manager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        pruneExpired(in: directory)
        let url = directory.appendingPathComponent("\(UUID()).m3u8")
        try Data(contents.utf8).write(to: url, options: .atomic)
        return url
    }
}
