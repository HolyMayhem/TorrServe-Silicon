enum LibraryScrollPreviewSize: Int, CaseIterable {
    case small = 100
    case medium = 500
    case large = 1000

    func torrents(language: AppLanguage) -> [NativeTorrent] {
        let label = language == .russian ? "Тестовая раздача" : "Test torrent"
        let category = language == .russian ? "Тест прокрутки" : "Scroll test"
        return (1...rawValue).map { index in
            let resolution = index.isMultiple(of: 3) ? "2160p" : "1080p"
            return NativeTorrent(
                libraryPreviewIndex: index,
                title: "\(label) \(index) · \(resolution)",
                category: category
            )
        }
    }
}

extension NativeTorrent {
    fileprivate init(libraryPreviewIndex index: Int, title: String, category: String) {
        let isActive = index.isMultiple(of: 7)
        self.title = title
        self.category = category
        poster = ""
        data = nil
        timestamp = -Int64(index)
        name = nil
        hash = ""
        stat = isActive ? 3 : 0
        statString = ""
        loadedSize = 0
        torrentSize = Int64(1 + index % 20) * 1_073_741_824
        preloadedBytes = 0
        preloadSize = 0
        downloadSpeed = isActive ? 2_500_000 : 0
        uploadSpeed = 0
        totalPeers = isActive ? 12 : 0
        activePeers = isActive ? 5 : 0
        connectedSeeders = isActive ? 3 : 0
        fileStats = []
        allFiles = []
        playableFiles = []
    }
}
