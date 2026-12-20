import AppKit
import SwiftUI

struct CatalogPlaybackSheet: View {
    fileprivate struct FileRow: Equatable {
        let id: String
        let file: NativeTorrentFile
        let size: String

        init(file: NativeTorrentFile) {
            id = file.stableID
            self.file = file
            size = SearchFormat.fileSize(file.length)
        }
    }

    let torrent: NativeTorrent
    let library: LibraryViewModel
    let text: CatalogText

    @Environment(\.dismiss) private var dismiss
    @State private var loadedTorrent: NativeTorrent?
    @State private var fileRows: [FileRow] = []
    @State private var selectedFile: String?
    @State private var loadingFailed = false
    @State private var playbackError: String?
    @State private var retry = 0

    private var current: NativeTorrent { loadedTorrent ?? torrent }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text("Choose a file to play", "Выберите файл для воспроизведения")).font(.title2)
            Text(torrent.displayTitle).foregroundStyle(.secondary).lineLimit(2)

            if !fileRows.isEmpty {
                CatalogFileTable(rows: fileRows, selection: $selectedFile)
                    .frame(minHeight: 140, maxHeight: 270)
            } else if loadingFailed {
                Label(text("No playable files are available yet.", "Файлы для воспроизведения пока недоступны."),
                      systemImage: "exclamationmark.circle")
                Button(text("Retry", "Повторить")) { retry += 1 }
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(text("Waiting for TorrServer…", "Ожидание TorrServer…")).foregroundStyle(.secondary)
                }
            }
            if let playbackError {
                Text(playbackError).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(text("Close", "Закрыть")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(text("Play", "Воспроизвести")) {
                    guard let row = fileRows.first(where: { $0.id == selectedFile }) else { return }
                    do {
                        try library.launchPlayback(
                            torrent: current,
                            file: row.file,
                            using: library.playerChoice
                        )
                        dismiss()
                    } catch {
                        playbackError = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedFile == nil)
            }
        }
        .padding(20)
        .frame(idealWidth: 500)
        .task(id: retry) { await loadFiles() }
    }

    private func loadFiles() async {
        loadingFailed = false
        if !current.playableFiles.isEmpty {
            prepareFileRows(current.playableFiles)
            return
        }
        guard !torrent.hash.isEmpty else {
            loadingFailed = true
            return
        }
        for _ in 0..<10 {
            let refreshed = try? await library.api.torrent(hash: torrent.hash)
            guard !Task.isCancelled else { return }
            if let refreshed, !refreshed.playableFiles.isEmpty {
                loadedTorrent = refreshed
                prepareFileRows(refreshed.playableFiles)
                return
            }
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
        }
        if !Task.isCancelled { loadingFailed = true }
    }

    private func prepareFileRows(_ files: [NativeTorrentFile]) {
        let rows = files.map(FileRow.init)
        fileRows = rows
        selectedFile = rows.first?.id
    }
}

private struct CatalogFileTable: NSViewRepresentable {
    let rows: [CatalogPlaybackSheet.FileRow]
    @Binding var selection: String?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = .width
        table.headerView = nil
        table.style = .plain
        table.dataSource = context.coordinator
        table.delegate = context.coordinator

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        context.coordinator.update(table, rows: rows, selection: $selection)
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private var rows: [CatalogPlaybackSheet.FileRow] = []
        private var selection: Binding<String?>?
        private var applyingUpdate = false

        func update(_ table: NSTableView, rows: [CatalogPlaybackSheet.FileRow], selection: Binding<String?>) {
            self.selection = selection
            applyingUpdate = true
            defer { applyingUpdate = false }

            if self.rows != rows {
                self.rows = rows
                table.reloadData()
            }

            let index = rows.firstIndex { $0.id == selection.wrappedValue } ?? -1
            guard index != table.selectedRow else { return }
            if index >= 0 {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                table.scrollRowToVisible(index)
            } else {
                table.deselectAll(nil)
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applyingUpdate, let table = notification.object as? NSTableView else { return }
            let index = table.selectedRow
            selection?.wrappedValue = rows.indices.contains(index) ? rows[index].id : nil
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
            let cell = tableView.makeView(withIdentifier: FileCell.reuseIdentifier, owner: self) as? FileCell
                ?? FileCell()
            cell.textField?.stringValue = rows[index].file.displayName
            cell.sizeLabel.stringValue = rows[index].size
            return cell
        }
    }

    private final class FileCell: NSTableCellView {
        static let reuseIdentifier = NSUserInterfaceItemIdentifier("CatalogFileCell")
        let sizeLabel = NSTextField(labelWithString: "")

        init() {
            super.init(frame: .zero)
            identifier = Self.reuseIdentifier

            let title = NSTextField(labelWithString: "")
            title.lineBreakMode = .byTruncatingTail
            sizeLabel.textColor = .secondaryLabelColor
            sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            textField = title

            title.translatesAutoresizingMaskIntoConstraints = false
            sizeLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(title)
            addSubview(sizeLabel)
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                title.centerYAnchor.constraint(equalTo: centerYAnchor),
                title.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -12),
                sizeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                sizeLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}
