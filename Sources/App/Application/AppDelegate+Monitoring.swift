import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
extension AppDelegate {
    func updatePopoverMaterial(with torrents: [NativeTorrent]) {
        popoverModel.activeTorrentCount = torrents.filter(\.isActive).count
        let active = torrents.first(where: \.isActive)
        let selected = active ?? torrents.first
        popoverModel.activeTitle = selected?.displayTitle
        popoverModel.materialIsActive = active != nil
        popoverModel.activeSizeText = selected.map {
            Self.formatFileSize($0.torrentSize)
        } ?? ""
        popoverModel.bufferProgress = selected?.menuBufferProgress
        popoverModel.seeders = selected?.connectedSeeders ?? 0
        popoverModel.peers = selected.map {
            max($0.activePeers, $0.totalPeers)
        } ?? 0
    }

    func refreshQRCode() {
        let localURL = LocalWebUIAddress.url()
        popoverModel.webUIAddress = localURL.absoluteString
        popoverModel.qrImage = QRCodeGenerator.image(for: localURL.absoluteString)
    }

    func updateUI(for state: TorrServerProcessController.State) {
        let hasPath = hasExecutablePath
        updateSpeedMonitor(for: state)

        if isDownloading {
            let transferTitle = mainWindowModel.torrServerUpdateActivity?.title(
                language: currentLanguage
            ) ?? texts.downloading
            applyUIState(ServerPresentationState(
                dotColor: .systemOrange,
                statusText: transferTitle,
                statusTooltip: mainWindowModel.torrServerUpdateActivity?.detail(
                    language: currentLanguage
                ) ?? texts.downloading,
                canStart: false,
                canStop: false,
                canBrowse: false,
                canDownload: false,
                canOpenWeb: false,
                canEditPath: false,
                menuStatus: transferTitle
            ))
            return
        }

        switch state {
        case .stopped:
            clearServerConnectionIssue()
            applyUIState(ServerPresentationState(
                dotColor: .systemGray,
                statusText: hasPath ? texts.stopped : texts.chooseOrDownload,
                statusTooltip: hasPath ? texts.stopped : texts.chooseOrDownload,
                canStart: hasPath,
                canStop: false,
                canBrowse: true,
                canDownload: true,
                canOpenWeb: true,
                canEditPath: true,
                menuStatus: hasPath ? texts.stopped : texts.torrServerNotSelected
            ))
            loadedTorrServerSettings = nil
            mainWindowModel.hasLoadedServerSettings = false

        case .running(let pid):
            applyUIState(ServerPresentationState(
                dotColor: .systemGreen,
                statusText: texts.running(pid: pid),
                statusTooltip: texts.running(pid: pid),
                canStart: false,
                canStop: true,
                canBrowse: false,
                canDownload: false,
                canOpenWeb: true,
                canEditPath: false,
                menuStatus: texts.running(pid: pid)
            ))
            refreshConnectedServer()

        case .external(let version):
            clearServerConnectionIssue()
            let status = currentLanguage == .russian
                ? "Подключено к \(version.displayName)"
                : "Connected to \(version.displayName)"
            applyUIState(ServerPresentationState(
                dotColor: .systemGreen,
                statusText: status,
                statusTooltip: status,
                canStart: false,
                canStop: false,
                canBrowse: true,
                canDownload: true,
                canOpenWeb: true,
                canEditPath: true,
                menuStatus: status
            ))
            refreshConnectedServer()

        case .stopping:
            clearServerConnectionIssue()
            applyUIState(ServerPresentationState(
                dotColor: .systemOrange,
                statusText: texts.stopping,
                statusTooltip: texts.stopping,
                canStart: false,
                canStop: false,
                canBrowse: false,
                canDownload: false,
                canOpenWeb: false,
                canEditPath: false,
                menuStatus: texts.stopping
            ))

        case .failed(let message):
            clearServerConnectionIssue()
            applyUIState(ServerPresentationState(
                dotColor: .systemRed,
                statusText: texts.error(message),
                statusTooltip: texts.errorTooltip(message),
                canStart: hasPath,
                canStop: false,
                canBrowse: true,
                canDownload: true,
                canOpenWeb: true,
                canEditPath: true,
                menuStatus: texts.launchError
            ))
        }
    }

    private func refreshConnectedServer() {
        refreshStorage()
        offlineDownloadManager.resumePendingDownloadsIfPossible()
        if settingsWindow?.isVisible == true,
           !mainWindowModel.hasLoadedServerSettings {
            loadTorrServerSettings()
        }
    }

    func handleServerConnectionIssue(_ issue: String?) {
        guard let issue, !issue.isEmpty else {
            clearServerConnectionIssue()
            return
        }

        guard processController.isAvailable else {
            clearServerConnectionIssue()
            return
        }

        consecutiveServerConnectionFailures += 1
        guard consecutiveServerConnectionFailures >= 2 else { return }
        if mainWindowModel.serverConnectionIssue != issue {
            mainWindowModel.serverConnectionIssue = issue
        }
    }

    func clearServerConnectionIssue() {
        consecutiveServerConnectionFailures = 0
        if mainWindowModel.serverConnectionIssue != nil {
            mainWindowModel.serverConnectionIssue = nil
        }
    }

    func updateSpeedMonitor(for state: TorrServerProcessController.State) {
        let shouldRun: Bool
        switch state {
        case .running, .external:
            shouldRun = true
        default:
            shouldRun = false
        }

        if shouldRun {
            speedMonitor.start()
            startMenuBarMaterialTimer()
        } else {
            speedMonitor.stop()
            menuBarMaterialTimer?.invalidate()
            menuBarMaterialTimer = nil
            currentSpeedBytesPerSecond = nil
            speedHistory.removeAll()
            popoverModel.speedSamples = []
            updatePopoverMaterial(with: [])
        }
    }

    func startMenuBarMaterialTimer() {
        guard menuBarMaterialTimer == nil else { return }
        refreshPopoverMaterial()
        menuBarMaterialTimer = Timer.scheduledTimer(
            withTimeInterval: 2,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPopoverMaterial()
            }
        }
    }

    func recordSpeedSample(_ speed: Double?) {
        currentSpeedBytesPerSecond = speed

        if processController.isAvailable {
            speedHistory.append(max(speed ?? 0, 0))
            if speedHistory.count > 30 {
                speedHistory.removeFirst(speedHistory.count - 30)
            }
        }

        popoverModel.speedSamples = speedHistory
        refreshSpeedDisplay()
    }

    func handleNotification(for state: TorrServerProcessController.State) {
        guard !isActivatingTorrServerUpdate, !popoverModel.isRestarting else { return }
        switch state {
        case .running:
            guard !hasAnnouncedRunningState else { return }
            hasAnnouncedRunningState = true
            notificationController.send(
                event: .serverStarted,
                title: texts.serverStartedNotificationTitle,
                body: texts.serverStartedNotificationMessage
            )

        case .failed(let message):
            hasAnnouncedRunningState = false
            notificationController.send(
                event: .criticalError,
                title: texts.errorNotificationTitle,
                body: message
            )

        case .stopped:
            if hasAnnouncedRunningState {
                notificationController.send(
                    event: .serverStopped,
                    title: texts.serverStoppedNotificationTitle,
                    body: texts.serverStoppedNotificationMessage
                )
            }
            hasAnnouncedRunningState = false

        case .stopping, .external:
            break
        }
    }

    func applyUIState(_ state: ServerPresentationState) {
        mainWindowModel.statusKind = mainStatusKind(for: state.dotColor)
        mainWindowModel.statusText = state.statusText
        mainWindowModel.statusTooltip = state.statusTooltip
        mainWindowModel.canStart = state.canStart
        mainWindowModel.canStop = state.canStop
        mainWindowModel.canOpenWeb = state.canOpenWeb
        mainWindowModel.canBrowse = state.canBrowse
        mainWindowModel.canDownload = state.canDownload
        mainWindowModel.canEditPath = state.canEditPath
        mainWindowModel.launchAtLogin = launchAtLoginController.isEnabled
        mainWindowModel.autoStartServer = UserDefaults.standard.bool(forKey: autoStartServerKey)
        mainWindowModel.autoUpdateTorrServer = UserDefaults.standard.bool(
            forKey: autoUpdateTorrServerKey
        )
        mainWindowModel.hideDockIcon = UserDefaults.standard.bool(forKey: hideDockIconKey)
        if !isNotificationAuthorizationPending {
            mainWindowModel.notificationsEnabled = UserDefaults.standard.bool(
                forKey: notificationsEnabledKey
            )
        }
        mainWindowModel.notificationPreferences = AppNotificationPreferences.load()
        mainWindowModel.showsOfflineSection = UserDefaults.standard.bool(forKey: showsOfflineSectionKey)
        mainWindowModel.speedUnit = currentSpeedDisplayUnit

        popoverModel.statusKind = mainStatusKind(for: state.dotColor)
        popoverModel.statusText = state.menuStatus
        popoverModel.isRunning = processController.isAvailable
        if !popoverModel.isRunning { cancelMenuBarCacheRefresh() }
        popoverModel.canStart = state.canStart
        popoverModel.canStop = state.canStop
        popoverModel.canOpenWeb = state.canOpenWeb
        popoverModel.canDownload = state.canDownload
        popoverModel.isDownloading = isDownloading
        refreshSpeedDisplay()
    }

    func mainStatusKind(for color: NSColor) -> MainStatusKind {
        if color == .systemGreen {
            return .running
        }
        if color == .systemOrange {
            return .working
        }
        if color == .systemRed {
            return .failed
        }
        return .stopped
    }

    func refreshSpeedDisplay() {
        guard statusItem != nil else { return }

        let isServerRunning = processController.isAvailable
        let speedText = currentSpeedBytesPerSecond.map {
            SpeedFormatter.string(
                bytesPerSecond: $0,
                unit: currentSpeedDisplayUnit
            )
        } ?? SpeedFormatter.string(
            bytesPerSecond: 0,
            unit: currentSpeedDisplayUnit
        )
        if mainWindowModel.sidebarSpeed.text != speedText {
            mainWindowModel.sidebarSpeed.text = speedText
        }
        if popoverModel.speedText != speedText { popoverModel.speedText = speedText }
        if popoverModel.speedSamples != speedHistory { popoverModel.speedSamples = speedHistory }

        let shouldShowSpeed = isSpeedDisplayEnabled
            && isServerRunning
            && (currentSpeedBytesPerSecond ?? 0) > 0
        let title = shouldShowSpeed ? speedText : ""
        let itemLength = title.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        if statusItem.length != itemLength { statusItem.length = itemLength }

        if let button = statusItem.button {
            if button.image == nil { button.image = MenuBarIcon.makeImage() }
            let buttonTitle = title.isEmpty ? "" : "\(title) "
            if button.title != buttonTitle { button.title = buttonTitle }
            let toolTip = title.isEmpty ? "TorrServer" : "TorrServer · \(title)"
            if button.toolTip != toolTip { button.toolTip = toolTip }
        }
    }

    static func formatFileSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 MB" }

        let value = Double(bytes)
        if value >= 1024 * 1024 * 1024 {
            return String(format: "%.1f GB", value / 1024 / 1024 / 1024)
        }

        return String(format: "%.0f MB", value / 1024 / 1024)
    }

    func initialExecutablePath() -> String {
        let savedPath = UserDefaults.standard.string(forKey: savedPathKey) ?? ""
        let bundledPath = Bundle.main.url(
            forResource: torrServerExecutableName,
            withExtension: nil
        )?.path

        return TorrServerExecutablePath.resolve(saved: savedPath, bundled: bundledPath)
    }

    func saveCurrentPath() {
        UserDefaults.standard.set(executablePath, forKey: savedPathKey)
    }

    func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
