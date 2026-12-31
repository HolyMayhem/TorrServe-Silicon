import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var mainModel: MainWindowModel
    @ObservedObject var model: LibraryViewModel
    let offlineDownloadManager: OfflineDownloadManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var magnetFieldIsFocused: Bool
    @State private var searchFieldIsFocused = false
    @State private var completedDownloads: [OfflineDownloadRecord] = []
    @State private var hasActiveCompletion = false
    @State private var isResolvingDrop = false
    @State private var listWidth: CGFloat = 314
    @GestureState private var listWidthDrag: CGFloat = 0
    @State private var compactHeaderHeight: CGFloat = 82
    @State private var compactFooterHeight: CGFloat = 40
    @State private var compactScrollIndicator = AppScrollIndicatorState()

    private let libraryContentInset: CGFloat = 14
    private let compactFadeLength: CGFloat = 17

    private var texts: LibraryTexts {
        LibraryTexts(language: mainModel.language)
    }

    var body: some View {
        ScrollViewReader { proxy in
            libraryContent
                .onChange(of: model.selectionNavigationRevision) { _, _ in
                    if let id = model.selectedTorrentID { proxy.scrollTo(id) }
                }
        }
        .alert(
            texts.removeMaterialQuestion(count: model.pendingDeletionTorrents.count),
            isPresented: deletionAlertIsPresented
        ) {
            Button(texts.cancel, role: .cancel) {
                model.cancelRemoval()
            }
            Button(texts.remove, role: .destructive) {
                model.confirmRemoval()
            }
        } message: {
            Text(deletionAlertMessage)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $model.showsMagnetSheet) {
            magnetSheet
        }
        .alert(item: $model.alert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .onAppear {
            model.startPolling()
        }
        .onChange(of: mainModel.searchFocusRevision) { _, _ in
            searchFieldIsFocused = true
        }
        .onDisappear {
            model.stopPolling()
        }
        .onReceive(offlineDownloadManager.$completedDownloads.removeDuplicates()) {
            completedDownloads = $0
        }
        .onReceive(offlineDownloadManager.$state.map { state in
            if case .completed = state { return true }
            return false
        }.removeDuplicates()) {
            hasActiveCompletion = $0
        }
        .onDrop(
            of: [UTType.fileURL.identifier],
            isTargeted: $model.isDropTargeted,
            perform: handleDrop
        )
        .background {
            LibraryKeyboardShortcutMonitor(perform: handleKeyboardCommand)
            .frame(width: 0, height: 0)
        }
    }

    private var deletionAlertIsPresented: Binding<Bool> {
        Binding(
            get: { !model.pendingDeletionTorrents.isEmpty },
            set: { isPresented in
                if !isPresented {
                    model.cancelRemoval()
                }
            }
        )
    }

    private var deletionAlertMessage: String {
        let torrents = model.pendingDeletionTorrents
        let subject = torrents.count > 1
            ? texts.selectedMaterialCount(torrents.count)
            : (torrents.first?.displayTitle ?? "")
        return "\(subject)\n\n\(texts.removeMaterialHint(count: torrents.count))"
    }

    private var libraryContent: some View {
        let torrents = mainModel.isServerAvailable ? model.filteredTorrents : []
        let preview = model.filterTorrents(mainModel.libraryScrollPreview)
        return Group {
            if model.displayMode == .compact {
                GeometryReader { proxy in
                    let dividerWidth: CGFloat = 8
                    let maximumWidth = max(300, proxy.size.width - 490 - dividerWidth)
                    let baseWidth = min(listWidth, maximumWidth)
                    let width = min(max(300, baseWidth + listWidthDrag), maximumWidth)
                    HStack(spacing: 0) {
                        torrentListPanel(torrents, preview: preview)
                            .frame(width: width)

                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 1)
                            .frame(width: dividerWidth)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(coordinateSpace: .global)
                                .updating($listWidthDrag) { value, offset, _ in offset = value.translation.width }
                                .onEnded { value in
                                    listWidth = min(max(300, baseWidth + value.translation.width), maximumWidth)
                                })
                            .onHover { inside in
                                (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
                            }
                            .accessibilityLabel(mainModel.language == .russian ? "Ширина списка" : "List width")
                            .accessibilityValue("\(Int(width))")
                            .accessibilityAdjustableAction { direction in
                                switch direction {
                                case .increment: listWidth = min(baseWidth + 16, maximumWidth)
                                case .decrement: listWidth = max(baseWidth - 16, 300)
                                @unknown default: break
                                }
                            }

                        torrentDetailPanel
                            .frame(maxWidth: .infinity)
                    }
                }
            } else {
                visualLibrary(torrents, preview: preview)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func torrentListPanel(_ torrents: [NativeTorrent], preview: [NativeTorrent]) -> some View {
        ZStack {
            Group {
                if !mainModel.isServerAvailable && mainModel.libraryScrollPreview.isEmpty {
                    serverUnavailable
                        .padding(.horizontal, libraryContentInset)
                        .padding(.top, compactHeaderHeight)
                        .padding(.bottom, compactFooterHeight)
                } else if torrents.isEmpty && preview.isEmpty {
                    emptyLibrary
                        .padding(.horizontal, libraryContentInset)
                        .padding(.top, compactHeaderHeight)
                        .padding(.bottom, compactFooterHeight)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            torrentRows(torrents, preview: preview)
                        }
                        .padding(.horizontal, libraryContentInset)
                        .padding(.top, compactHeaderHeight)
                        .padding(.bottom, compactFooterHeight)
                        .padding(.vertical, 2)
                        .background { AppNativeScrollIndicatorHider() }
                    }
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: AppScrollMetrics.self) { geometry in
                        AppScrollMetrics(geometry)
                    } action: { _, metrics in
                        compactScrollIndicator.metrics = metrics
                    }
                    .onScrollPhaseChange { _, phase in
                        compactScrollIndicator.setScrolling(phase.isScrolling, reduceMotion: reduceMotion)
                    }
                    .mask {
                        AppScrollContentMask(
                            topInset: compactHeaderHeight,
                            bottomInset: compactFooterHeight,
                            fadeLength: compactFadeLength
                        )
                    }
                    .overlay {
                        AppScrollIndicatorOverlay(
                            state: compactScrollIndicator,
                            topInset: compactHeaderHeight,
                            bottomInset: compactFooterHeight
                        )
                    }
                    .onDisappear {
                        compactScrollIndicator.isVisible = false
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 0) {
                compactLibraryHeader
                    .padding(.bottom, compactFadeLength)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        if $0 > 0 { compactHeaderHeight = $0 }
                    }
                Spacer(minLength: 0)
                compactLibraryFooter
                    .padding(.top, compactFadeLength)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        if $0 > 0 { compactFooterHeight = $0 }
                    }
            }
            .padding(.horizontal, libraryContentInset)
        }
        .padding(.top, 14)
        .overlay {
            if model.isDropTargeted {
                Rectangle()
                    .stroke(Color.accentColor, style: StrokeStyle(
                        lineWidth: 2,
                        dash: [6, 4]
                    ))
            }
        }
    }

    private var librarySearchField: some View {
        Group {
            if #available(macOS 26.0, *) {
                librarySearchControl.glassEffect(.regular, in: Capsule())
            } else {
                librarySearchControl
                    .background(.regularMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
            }
        }
    }

    private var librarySearchControl: some View {
        LibrarySearchField(
            placeholder: texts.search,
            text: $model.searchText,
            isFocused: $searchFieldIsFocused
        )
        .padding(.horizontal, LibrarySearchField.horizontalPadding)
        .frame(height: LibrarySearchField.height)
    }

    private var compactLibraryHeader: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack {
                    Label(texts.library, systemImage: "film.stack")
                        .font(.headline)

                    Spacer()

                    LibraryModePicker(model: model, language: mainModel.language)

                    Button {
                        model.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isRefreshing || !mainModel.isServerAvailable)
                    .help(texts.refresh)

                    Menu {
                        Button {
                            model.showsMagnetSheet = true
                        } label: {
                            Label(texts.addMagnet, systemImage: "link")
                        }

                        Button {
                            model.chooseTorrentFiles(language: mainModel.language)
                        } label: {
                            Label(texts.addTorrentFile, systemImage: "doc.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 17))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(model.isAdding || !mainModel.isServerAvailable)
                }

                librarySearchField
            }
        }
    }

    private var compactLibraryFooter: some View {
        VStack(spacing: 0) {
            HStack {
                if model.isAdding {
                    ProgressView()
                        .controlSize(.small)
                    Text(texts.adding)
                } else {
                    Text(texts.itemCount(model.torrents.count + mainModel.libraryScrollPreview.count))
                }

                Spacer()

                Label(texts.dropHint, systemImage: "arrow.down.doc")
            }
            .font(.caption2)
            .foregroundStyle(model.isDropTargeted ? Color.accentColor : .secondary)
        }
        .padding(.bottom, 14)
    }

    private func visualLibrary(_ torrents: [NativeTorrent], preview: [NativeTorrent]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(texts.library, systemImage: "film.stack")
                    .font(.headline)

                librarySearchField
                    .frame(maxWidth: 260)

                Spacer()

                LibraryModePicker(model: model, language: mainModel.language)

                Button { model.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .disabled(model.isRefreshing || !mainModel.isServerAvailable)

                Menu {
                    Button {
                        model.showsMagnetSheet = true
                    } label: {
                        Label(texts.addMagnet, systemImage: "link")
                    }
                    Button {
                        model.chooseTorrentFiles(language: mainModel.language)
                    } label: {
                        Label(texts.addTorrentFile, systemImage: "doc.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 17))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(model.isAdding || !mainModel.isServerAvailable)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)

            Divider()

            if !mainModel.isServerAvailable && mainModel.libraryScrollPreview.isEmpty {
                serverUnavailable
            } else if torrents.isEmpty && preview.isEmpty {
                emptyLibrary
            } else {
                AppFadingScrollView(fadeLength: 42) {
                    if model.displayMode == .posters {
                        LazyVGrid(
                            // Let the adaptive columns consume the complete
                            // width between the identical 14 pt edge insets.
                            columns: [GridItem(.adaptive(minimum: 150), spacing: 14)],
                            spacing: 16
                        ) {
                            torrentRows(torrents, preview: preview)
                        }
                        .padding(libraryContentInset)
                    } else {
                        LazyVStack(spacing: 12) {
                            torrentRows(torrents, preview: preview)
                        }
                        .padding(libraryContentInset)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func torrentRows(_ torrents: [NativeTorrent], preview: [NativeTorrent]) -> some View {
        ForEach(torrents) { torrent in
            let hasDownloads = !completedDownloads.isEmpty || hasActiveCompletion
            torrentRow(
                torrent,
                metadata: model.metadata(for: torrent),
                isSelected: model.selectedTorrentIDs.contains(torrent.id),
                isDownloaded: hasDownloads && model.isTorrentDownloaded(torrent),
                select: { select(torrent) },
                play: { model.playFirstFile(in: torrent, language: mainModel.language) }
            )
            .contextMenu {
                TorrentContextMenu(
                    torrent: torrent,
                    model: model,
                    offlineDownloadManager: offlineDownloadManager,
                    language: mainModel.language
                )
            }
        }
        ForEach(preview) { torrent in
            torrentRow(torrent, metadata: nil, isSelected: false, isDownloaded: false, select: {}, play: {})
                .disabled(true)
        }
    }

    @ViewBuilder
    private func torrentRow(
        _ torrent: NativeTorrent,
        metadata: LibraryMetadata?,
        isSelected: Bool,
        isDownloaded: Bool,
        select: @escaping () -> Void,
        play: @escaping () -> Void
    ) -> some View {
        switch model.displayMode {
        case .compact:
            TorrentLibraryRow(
                torrent: torrent, metadata: metadata, language: mainModel.language,
                isSelected: isSelected, isDownloaded: isDownloaded, action: select
            )
        case .posters:
            TorrentPosterCard(
                torrent: torrent, metadata: metadata, language: mainModel.language,
                isSelected: isSelected, isDownloaded: isDownloaded, select: select, play: play
            )
        case .cards:
            TorrentLargeCard(
                torrent: torrent, metadata: metadata, language: mainModel.language,
                translationMode: mainModel.overviewTranslationMode,
                isSelected: isSelected, isDownloaded: isDownloaded, select: select, play: play
            )
        }
    }

    @ViewBuilder
    private var torrentDetailPanel: some View {
        if let torrent = model.selectedTorrent {
            TorrentDetailView(
                torrent: torrent,
                model: model,
                offlineDownloadManager: offlineDownloadManager,
                metadata: model.metadata(for: torrent),
                language: mainModel.language,
                translationMode: mainModel.overviewTranslationMode,
                contentInset: libraryContentInset
            )
            .padding(.vertical, 14)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(.secondary)
                Text(texts.selectMaterial)
                    .font(.headline)
                Text(texts.selectMaterialHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(14)
        }
    }

    private var magnetSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(texts.addMagnet, systemImage: "link.badge.plus")
                .font(.title3.weight(.semibold))

            TextField("magnet:?xt=urn:btih:…", text: $model.magnetInput)
                .textFieldStyle(.roundedBorder)
                .focused($magnetFieldIsFocused)

            HStack {
                Text(texts.magnetHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button(texts.cancel) {
                    model.showsMagnetSheet = false
                }

                Button(texts.add) {
                    model.addMagnet(language: mainModel.language)
                    model.showsMagnetSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.magnetInput.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear {
            DispatchQueue.main.async {
                magnetFieldIsFocused = true
            }
        }
    }

    private var serverUnavailable: some View {
        VStack(spacing: 10) {
            Image(systemName: "bolt.slash.circle")
                .font(.system(size: 30, weight: .light))
            Text(texts.serverUnavailable)
                .font(.headline)
            Text(texts.startServerFirst)
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label(texts.emptyLibrary, systemImage: "tray")
        } description: {
            Text(texts.emptyLibraryHint)
        } actions: {
            HStack {
                Button {
                    model.chooseTorrentFiles(language: mainModel.language)
                } label: {
                    Label(texts.addTorrentFile, systemImage: "doc.badge.plus")
                }
                .disabled(model.isAdding || !mainModel.isServerAvailable)
                .help(texts.addTorrentFile)

                Button {
                    model.showsMagnetSheet = true
                } label: {
                    Label(texts.addMagnet, systemImage: "link.badge.plus")
                }
                .disabled(model.isAdding || !mainModel.isServerAvailable)
                .help(texts.addMagnet)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard mainModel.isServerAvailable, !model.isAdding, !isResolvingDrop, !fileProviders.isEmpty else {
            return false
        }

        isResolvingDrop = true
        Task { @MainActor in
            defer { isResolvingDrop = false }
            var urls: [URL] = []
            for provider in fileProviders {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        let resolved = (item as? URL) ?? (item as? Data).flatMap {
                            URL(dataRepresentation: $0, relativeTo: nil)
                        }
                        continuation.resume(returning: resolved)
                    }
                }
                if let url, url.isFileURL, url.pathExtension.lowercased() == "torrent" {
                    urls.append(url)
                }
            }
            guard mainModel.isServerAvailable else { return }
            model.addTorrentFiles(urls, language: mainModel.language)
        }
        return true
    }

    private func select(_ torrent: NativeTorrent) {
        searchFieldIsFocused = false
        model.select(
            torrent,
            extendingSelection: NSEvent.modifierFlags.contains(.command)
        )
    }

    private func handleKeyboardCommand(_ command: LibraryKeyboardCommand) -> Bool {
        guard !model.showsMagnetSheet, !model.showsPlayerSetup,
              model.pendingDeletionTorrents.isEmpty, model.alert == nil else { return false }
        switch command {
        case .delete: return mainModel.isServerAvailable && handleDeleteKey()
        case .play: return handleReturnKey()
        case .paste: return handlePaste()
        case .selectAll:
            guard mainModel.isServerAvailable else { return false }
            model.selectAllVisibleTorrents()
        case .deselectAll, .escape:
            model.clearSelection()
        case .copyStream:
            guard let torrent = model.selectedTorrent, !torrent.playableFiles.isEmpty else { return false }
            model.copyStreamURL(for: torrent)
        case .previous: model.moveSelection(by: -1)
        case .next: model.moveSelection(by: 1)
        }
        return true
    }

    private func handleDeleteKey() -> Bool {
        guard !model.showsMagnetSheet,
              model.pendingDeletionTorrents.isEmpty,
              !model.selectedTorrents.isEmpty else {
            return false
        }
        model.requestRemovalOfSelection()
        return true
    }

    private func handleReturnKey() -> Bool {
        guard !model.showsMagnetSheet,
              model.pendingDeletionTorrents.isEmpty else {
            return false
        }
        return model.playSelectedFirstFile(language: mainModel.language)
    }

    private func handlePaste() -> Bool {
        guard mainModel.isServerAvailable,
              !model.isAdding,
              !model.showsMagnetSheet,
              model.pendingDeletionTorrents.isEmpty,
              let magnetLink = LibraryPasteboard.magnetLink(
                  from: NSPasteboard.general.string(forType: .string)
              ) else {
            return false
        }

        model.magnetInput = magnetLink
        model.addMagnet(language: mainModel.language)
        return true
    }
}

enum LibraryPasteboard {
    static func magnetLink(from value: String?) -> String? {
        guard let value else { return nil }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedValue.lowercased().hasPrefix("magnet:?") else { return nil }
        return trimmedValue
    }
}
