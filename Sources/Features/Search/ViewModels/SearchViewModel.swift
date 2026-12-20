import AppKit
import Combine
import Foundation

private let jackettServerURLKey = "JackettServerURL"
private let jackettAPIKeyKey = "JackettAPIKey"
private let jackettEndpointKey = "JackettEndpoint"
private let automaticJackettKey = "JackettAutomatic"
private let lastAutomaticJackettURLKey = "JackettLastAutomaticURL"


@MainActor
final class SearchViewModel: ObservableObject {
    @Published var serverURL: String
    @Published var apiKey: String
    @Published var jackettEndpoint: JackettConfiguration.Endpoint
    @Published var query = ""
    @Published private(set) var catalogContext: CatalogTorrentContext?
    @Published private(set) var linkCatalogMetadata = true
    @Published var playbackTorrent: NativeTorrent?
    @Published private(set) var mode: TorrentSearchMode = .torrentSearch
    @Published private(set) var enabledProviders = Set(TorrentSearchProvider.allCases)
    @Published private(set) var hasSearched = false
    @Published private(set) var pendingSources: Set<String> = []
    @Published private(set) var sourceErrors: [String: String] = [:]
    @Published private(set) var totalSourceCount = 0
    @Published private(set) var successfulSourceCount = 0
    @Published var results: [JackettSearchResult] = [] {
        didSet { updateSortedResults() }
    }
    private(set) var sortedResults: [JackettSearchResult] = []
    @Published var selectedResultID: String?
    @Published private(set) var savedConfiguration: JackettConfiguration?
    @Published private(set) var automaticJackett = false
    @Published private(set) var lastAutomaticJackettURL: String?
    @Published var isSearching = false
    @Published var isTesting = false
    @Published var addingResultID: String?
    @Published var addedResultIDs: Set<String> = []
    @Published var connectionMessage = ""
    @Published var connectionIsHealthy = false
    @Published private(set) var jackettConnectionIsHealthy = false
    @Published var showsSettings = false
    @Published var alert: AppAlert?
    @Published var sortField: SearchSortField = .seeders {
        didSet {
            guard sortField != oldValue else { return }
            defaults.set(sortField.rawValue, forKey: "TorrentSearchSortField")
            updateSortedResults()
        }
    }
    @Published var sortAscending = false {
        didSet {
            guard sortAscending != oldValue else { return }
            defaults.set(sortAscending, forKey: "TorrentSearchSortAscending")
            updateSortedResults()
        }
    }

    var onTorrentAdded: ((String, CatalogTorrentContext?) -> Void)?

    private let torrentSearch: any TorrentSearchServing
    private let jackett: JackettClient
    private let automaticJackettClient = JackettClient.forAutomaticSearch()
    private let publicJackettServers: [JackettConfiguration]
    private let torrServer: any TorrServerServing
    private let credentialStore: any JackettCredentialStoring
    private let defaults: UserDefaults
    private var searchTask: Task<Void, Never>?
    private var searchRevision = 0
    private var activeSearchQuery: String?
    private var directQuery = ""
    private var searchMatchesCatalogQuery = false
    private var linkMetadataForCatalogQueries = true
    private var addedHashes: [String: String] = [:]

    init(
        jackett: JackettClient = JackettClient(),
        torrentSearch: any TorrentSearchServing = TorrentSearchClient(),
        torrServer: any TorrServerServing = NativeTorrServerAPI(),
        defaults: UserDefaults = .standard,
        credentialStore: any JackettCredentialStoring = JackettCredentialStore(),
        publicJackettServers: [JackettConfiguration] = JackettConfiguration.publicServers
    ) {
        self.jackett = jackett
        self.torrentSearch = torrentSearch
        self.torrServer = torrServer
        self.defaults = defaults
        self.credentialStore = credentialStore
        self.publicJackettServers = publicJackettServers
        jackettEndpoint = defaults.string(forKey: jackettEndpointKey).flatMap(JackettConfiguration.Endpoint.init(rawValue:)) ?? .jackett
        automaticJackett = defaults.bool(forKey: automaticJackettKey)
        if let storedAutomaticURL = defaults.string(forKey: lastAutomaticJackettURLKey),
           publicJackettServers.contains(where: { $0.serverURL == storedAutomaticURL }) {
            lastAutomaticJackettURL = storedAutomaticURL
        }
        let storedServerURL = defaults.string(forKey: jackettServerURLKey)
        serverURL = storedServerURL ?? "http://127.0.0.1:9117"
        let legacyAPIKey = defaults.string(forKey: jackettAPIKeyKey)
            ?? ""
        if let storedAPIKey = credentialStore.read(), !storedAPIKey.isEmpty {
            apiKey = storedAPIKey
        } else {
            apiKey = legacyAPIKey
            if !legacyAPIKey.isEmpty, credentialStore.save(legacyAPIKey) {
                defaults.removeObject(forKey: jackettAPIKeyKey)
            }
        }
        let storedConfiguration = JackettConfiguration(serverURL: serverURL, apiKey: apiKey, endpoint: jackettEndpoint)
        let hasSavedSettings = storedServerURL != nil || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isConfigured = hasSavedSettings && storedConfiguration.normalizedServerURL != nil
        savedConfiguration = isConfigured ? storedConfiguration : nil
        mode = defaults.string(forKey: "TorrentSearchMode").flatMap(TorrentSearchMode.init(rawValue:))
            ?? (isConfigured || automaticJackett ? .jackett : .torrentSearch)
        if let providers = defaults.stringArray(forKey: "TorrentSearchEnabledProviders") {
            enabledProviders = Set(providers.compactMap(TorrentSearchProvider.init(rawValue:)))
        }
        sortField = defaults.string(forKey: "TorrentSearchSortField").flatMap(SearchSortField.init(rawValue:)) ?? .seeders
        sortAscending = defaults.bool(forKey: "TorrentSearchSortAscending")
    }

    var configuration: JackettConfiguration {
        JackettConfiguration(serverURL: serverURL, apiKey: apiKey, endpoint: jackettEndpoint)
    }

    var jackettIsConfigured: Bool {
        return automaticJackett ? !publicJackettServers.isEmpty : savedConfiguration != nil
    }

    private var jackettCandidates: [JackettConfiguration] {
        guard mode.usesJackett else { return [] }
        guard automaticJackett else { return savedConfiguration.map { [$0] } ?? [] }
        var servers = publicJackettServers
        if let index = servers.firstIndex(where: { $0.serverURL == lastAutomaticJackettURL }), index > 0 {
            let lastSuccessful = servers.remove(at: index)
            servers.insert(lastSuccessful, at: 0)
        }
        return servers
    }

    var isConfigured: Bool {
        (mode.usesTorrentSearch && !enabledProviders.isEmpty) || (mode.usesJackett && jackettIsConfigured)
    }

    var completedSourceCount: Int { totalSourceCount - pendingSources.count }

    func setMode(_ mode: TorrentSearchMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        defaults.set(mode.rawValue, forKey: "TorrentSearchMode")
        invalidateSearch()
    }

    func setAutomaticJackett(_ enabled: Bool) {
        guard automaticJackett != enabled else { return }
        automaticJackett = enabled
        defaults.set(enabled, forKey: automaticJackettKey)
        connectionMessage = ""
        if mode.usesJackett { invalidateSearch() }
    }

    func setProvider(_ provider: TorrentSearchProvider, enabled: Bool) {
        if enabled { enabledProviders.insert(provider) } else { enabledProviders.remove(provider) }
        defaults.set(TorrentSearchProvider.allCases.filter(enabledProviders.contains).map(\.rawValue), forKey: "TorrentSearchEnabledProviders")
        invalidateSearch()
    }

    private func invalidateSearch() {
        searchTask?.cancel()
        searchRevision += 1
        searchTask = nil
        isSearching = false
        activeSearchQuery = nil
        results = []
        selectedResultID = nil
        hasSearched = false
        sourceErrors = [:]
        pendingSources = []
        totalSourceCount = 0
        successfulSourceCount = 0
    }

    var selectedResult: JackettSearchResult? {
        guard let selectedResultID else { return nil }
        return results.first { $0.id == selectedResultID }
    }

    private func updateSortedResults() {
        sortedResults = results.sorted { left, right in
            let leftValue = sortValue(for: left)
            let rightValue = sortValue(for: right)

            if sortField == .size {
                if leftValue <= 0, rightValue > 0 { return false }
                if rightValue <= 0, leftValue > 0 { return true }
            }

            if leftValue != rightValue {
                return sortAscending
                    ? leftValue < rightValue
                    : leftValue > rightValue
            }

            if left.seeders != right.seeders {
                return left.seeders > right.seeders
            }
            return left.title.localizedCaseInsensitiveCompare(right.title)
                == .orderedAscending
        }
    }

    private func saveSettings(_ configuration: JackettConfiguration) {
        let normalizedURL = configuration.normalizedServerURL?.absoluteString
            ?? configuration.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAPIKey = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        serverURL = normalizedURL
        apiKey = normalizedAPIKey
        defaults.set(normalizedURL, forKey: jackettServerURLKey)
        defaults.set(configuration.endpoint.rawValue, forKey: jackettEndpointKey)
        if credentialStore.save(normalizedAPIKey) {
            defaults.removeObject(forKey: jackettAPIKeyKey)
        } else {
            defaults.set(normalizedAPIKey, forKey: jackettAPIKeyKey)
        }
        savedConfiguration = JackettConfiguration(serverURL: normalizedURL, apiKey: normalizedAPIKey, endpoint: configuration.endpoint)
    }

    func testConnection(language: AppLanguage, closeOnSuccess: Bool = false) {
        guard !isTesting, !automaticJackett else { return }
        let candidate = configuration
        guard candidate.normalizedServerURL != nil else {
            connectionIsHealthy = false
            jackettConnectionIsHealthy = false
            connectionMessage = SearchTexts(language: language).enterSettings
            return
        }

        isTesting = true
        connectionMessage = ""
        Task {
            defer { isTesting = false }
            do {
                try await jackett.test(configuration: candidate)
                guard !automaticJackett, candidate == configuration else { return }
                if candidate != savedConfiguration, mode.usesJackett { invalidateSearch() }
                saveSettings(candidate)
                connectionIsHealthy = true
                jackettConnectionIsHealthy = true
                connectionMessage = SearchTexts(language: language).connectionReady
                if closeOnSuccess { showsSettings = false }
            } catch {
                guard !automaticJackett, candidate == configuration else { return }
                connectionIsHealthy = false
                jackettConnectionIsHealthy = false
                connectionMessage = error.localizedDescription
            }
        }
    }

    func searchCatalogTorrents(_ context: CatalogTorrentContext, language: AppLanguage) {
        if catalogContext == nil { directQuery = query }
        invalidateSearch()
        catalogContext = context
        linkMetadataForCatalogQueries = true
        query = context.queries.first ?? ""
        search(language: language)
    }

    func endCatalogSearch() {
        guard catalogContext != nil else { return }
        invalidateSearch()
        catalogContext = nil
        query = directQuery
    }

    func setLinkCatalogMetadata(_ enabled: Bool) {
        linkCatalogMetadata = enabled
        if searchMatchesCatalogQuery {
            linkMetadataForCatalogQueries = enabled
        }
    }

    func search(language: AppLanguage) {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        guard isConfigured else { showsSettings = true; return }
        guard !isSearching || activeSearchQuery != value else { return }

        searchTask?.cancel()
        searchRevision += 1
        let revision = searchRevision
        let providers = mode.usesTorrentSearch ? TorrentSearchProvider.allCases.filter(enabledProviders.contains) : []
        let jackettCandidates = self.jackettCandidates
        let usesAutomaticJackett = automaticJackett
        let catalogQueries = catalogContext?.queries ?? []
        searchMatchesCatalogQuery = catalogQueries.contains { $0.caseInsensitiveCompare(value) == .orderedSame }
        linkCatalogMetadata = searchMatchesCatalogQuery && linkMetadataForCatalogQueries
        let searchQueries = catalogQueries.first == value ? catalogQueries : [value]
        activeSearchQuery = value
        isSearching = true
        hasSearched = true
        results = []
        selectedResultID = nil
        sourceErrors = [:]
        pendingSources = Set(providers.map(\.title) + (jackettCandidates.isEmpty ? [] : ["Jackett"]))
        totalSourceCount = pendingSources.count
        successfulSourceCount = 0
        if mode.usesJackett && jackettCandidates.isEmpty {
            sourceErrors["Jackett"] = SearchTexts(language: language).enterSettings
        }
        connectionMessage = ""

        self.searchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.searchRevision == revision {
                    self.isSearching = false
                    self.activeSearchQuery = nil
                    self.searchTask = nil
                    self.pendingSources = []
                }
            }
            await withTaskGroup(of: TorrentSearchSourceOutcome.self) { group in
                for provider in providers {
                    let client = self.torrentSearch
                    group.addTask {
                        do {
                            let results = try await Self.firstMatchingQuery(searchQueries) { query in
                                try await client.search(query: query, provider: provider)
                            }
                            return TorrentSearchSourceOutcome(name: provider.title, results: results, error: nil)
                        } catch {
                            return TorrentSearchSourceOutcome(name: provider.title, results: [], error: error.localizedDescription)
                        }
                    }
                }
                if !jackettCandidates.isEmpty {
                    let client = usesAutomaticJackett ? self.automaticJackettClient : self.jackett
                    let unavailableMessage = usesAutomaticJackett ? SearchTexts(language: language).automaticJackettUnavailable : nil
                    group.addTask {
                        let outcome = await Self.searchJackett(
                            client: client,
                            candidates: jackettCandidates,
                            queries: searchQueries,
                            unavailableMessage: unavailableMessage
                        )
                        return outcome
                    }
                }
                for await outcome in group {
                    guard !Task.isCancelled, self.searchRevision == revision else { group.cancelAll(); return }
                    self.pendingSources.remove(outcome.name)
                    if let error = outcome.error {
                        self.sourceErrors[outcome.name] = error
                    } else {
                        if let configuration = outcome.jackettConfiguration {
                            if usesAutomaticJackett, self.lastAutomaticJackettURL != configuration.serverURL {
                                self.lastAutomaticJackettURL = configuration.serverURL
                                self.defaults.set(configuration.serverURL, forKey: lastAutomaticJackettURLKey)
                            }
                        }
                        self.successfulSourceCount += 1
                        self.results = TorrentSearchIdentity.merge(self.results + outcome.results)
                        if self.selectedResultID == nil { self.selectedResultID = self.sortedResults.first?.id }
                    }
                }
            }
            guard !Task.isCancelled, self.searchRevision == revision else { return }
            self.connectionIsHealthy = self.successfulSourceCount > 0
        }
    }

    private nonisolated static func searchJackett(
        client: JackettClient,
        candidates: [JackettConfiguration],
        queries: [String],
        unavailableMessage: String?
    ) async -> TorrentSearchSourceOutcome {
        var failure = ""
        for configuration in candidates {
            do {
                let results = try await firstMatchingQuery(queries) { query in
                    return try await client.search(query: query, configuration: configuration)
                }
                let outcome = TorrentSearchSourceOutcome(
                    name: "Jackett",
                    results: results,
                    error: nil,
                    jackettConfiguration: configuration
                )
                return outcome
            } catch {
                failure = error.localizedDescription
                if Task.isCancelled { break }
            }
        }
        let outcome = TorrentSearchSourceOutcome(
            name: "Jackett",
            results: [],
            error: unavailableMessage ?? failure
        )
        return outcome
    }

    private nonisolated static func firstMatchingQuery(
        _ queries: [String], search: (String) async throws -> [JackettSearchResult]
    ) async throws -> [JackettSearchResult] {
        for query in queries {
            try Task.checkCancellation()
            let results = try await search(query)
            if !results.isEmpty { return results }
        }
        return []
    }

    func select(_ result: JackettSearchResult) {
        selectedResultID = result.id
    }

    func toggleSortDirection() {
        sortAscending.toggle()
    }

    func add(
        _ result: JackettSearchResult,
        language: AppLanguage,
        serverIsRunning: Bool,
        watch: Bool = false
    ) {
        guard serverIsRunning else {
            alert = AppAlert(
                title: "TorrServer",
                message: SearchTexts(language: language).startServerFirst
            )
            return
        }
        guard addingResultID == nil else { return }

        let context = linkCatalogMetadata ? catalogContext : nil
        let configuration = savedConfiguration
        let client = result.automaticJackettConfiguration != nil && result.preferredLinkSource == .jackett
            ? automaticJackettClient : jackett
        let source = result.preferredLinkSource.rawValue
        addingResultID = result.id
        Task {
            defer { addingResultID = nil }
            var link = result.magnetURL != nil ? "magnet" : result.downloadURL == nil ? "missing" : "download"
            TorrentAddDiagnostics.event(stage: "link", source: source, link: link)
            do {
                if watch, let hash = addedHashes[result.id] {
                    do {
                        let existing = try await torrServer.torrent(hash: hash)
                        onTorrentAdded?(hash, context)
                        playbackTorrent = existing
                        TorrentAddDiagnostics.event(stage: "reused", source: source, link: link)
                        return
                    } catch is DecodingError {
                        throw TorrentAddError.unexpectedResponse
                    } catch {
                        // The torrent may have been removed since it was added from this search.
                        try Task.checkCancellation()
                    }
                }
                let payload = try await client.download(result, configuration: configuration)
                link = payload.kind
                TorrentAddDiagnostics.event(stage: "transfer", source: source, link: link)
                let poster = (context?.details?.item.poster ?? context?.item.poster ?? result.posterURL)?.absoluteString ?? ""
                let category = result.torrServerCategory
                let torrent: NativeTorrent

                switch payload {
                case .magnet(let magnet):
                    torrent = try await torrServer.addMagnet(
                        magnet,
                        title: result.title,
                        poster: poster,
                        category: category
                    )

                case .torrent(let data, let filename):
                    let values = try await torrServer.uploadTorrent(
                        data: data,
                        filename: filename,
                        title: result.title,
                        poster: poster,
                        category: category
                    )
                    guard let value = values.first else {
                        throw TorrentAddError.noAddedTorrent
                    }
                    torrent = value
                }

                let hash = torrent.hash.isEmpty ? result.infoHash : torrent.hash
                addedResultIDs.insert(result.id)
                if !hash.isEmpty { addedHashes[result.id] = hash }
                onTorrentAdded?(hash, context)
                TorrentAddDiagnostics.event(stage: "added", source: source, link: link)
                if watch {
                    if torrent.hash.isEmpty, !hash.isEmpty {
                        do {
                            playbackTorrent = try await torrServer.torrent(hash: hash)
                        } catch is DecodingError {
                            throw TorrentAddError.unexpectedResponse
                        }
                    } else {
                        playbackTorrent = torrent
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                let error = error as? TorrentAddError ?? .transferNetwork((error as NSError).code)
                TorrentAddDiagnostics.failure(error, source: source, link: link)
                alert = AppAlert(
                    title: SearchTexts(language: language).couldNotAdd,
                    message: error.message(language: language, source: source)
                )
            }
        }
    }

    func openJackett() {
        guard let url = configuration.normalizedServerURL else { return }
        NSWorkspace.shared.open(url)
    }

    func installJackett() {
        guard let url = URL(string: "https://github.com/Jackett/Jackett/releases/latest") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openJackettProject() {
        guard let url = URL(string: "https://github.com/Jackett/Jackett") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openDetails(for result: JackettSearchResult) {
        guard let url = result.detailsURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func sortValue(for result: JackettSearchResult) -> Int64 {
        switch sortField {
        case .seeders:
            return Int64(result.seeders)
        case .peers:
            return Int64(result.peers)
        case .size:
            return result.size
        }
    }
}
