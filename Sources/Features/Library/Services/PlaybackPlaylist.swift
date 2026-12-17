import Foundation

enum PlaybackPlaylist {
    enum Start: CaseIterable {
        case beginning
        case lastViewed

        func title(language: AppLanguage) -> String {
            switch self {
            case .beginning:
                return language == .russian ? "Полный плейлист" : "Full Playlist"
            case .lastViewed:
                return language == .russian ? "С последнего файла" : "From Last Played File"
            }
        }

        var systemImage: String {
            switch self {
            case .beginning: return "list.bullet.rectangle"
            case .lastViewed: return "play.square.stack"
            }
        }
    }

    static func files(in torrent: NativeTorrent, startingAt lastViewedFileID: Int?) -> ArraySlice<NativeTorrentFile> {
        let files = torrent.playableFiles
        guard let lastViewedFileID,
              torrent.allFiles.contains(where: { $0.id == lastViewedFileID }),
              let startIndex = files.firstIndex(where: { $0.id >= lastViewedFileID }) else {
            return files[...]
        }
        return files[startIndex...]
    }

    struct Entry {
        let title: String
        let url: URL
    }

    static func write(_ entries: [Entry]) throws -> URL {
        var contents = "#EXTM3U\n"
        for entry in entries {
            let title = entry.title.components(separatedBy: .newlines).joined(separator: " ")
            contents += "#EXTINF:-1,\(title)\n\(entry.url.absoluteString)\n"
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TorrServe-\(UUID()).m3u8")
        try Data(contents.utf8).write(to: url, options: .atomic)
        return url
    }
}
