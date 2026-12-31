import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
extension AppDelegate {
    @objc func chooseExecutable(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = texts.choosePanelTitle
        panel.message = texts.choosePanelMessage
        panel.prompt = texts.choosePanelPrompt
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            mainWindowModel.path = url.path
            saveCurrentPath()
            updateUI(for: processController.state)
            scheduleTorrServerUpdateCheck(clearingCurrentResult: true)
        }
    }

    @objc func downloadLatestTorrServer(_ sender: Any?) {
        guard !isDownloading, !popoverModel.isRestarting else { return }

        beginTorrServerTransfer(kind: .download, targetVersion: nil)

        downloader.downloadLatestDarwinArm64 { [weak self] progress in
            self?.updateTorrServerTransferProgress(progress)
        } completion: { [weak self] result in
            guard let self else { return }
            self.isDownloading = false

            switch result {
            case .success(let url):
                self.mainWindowModel.matrixDowngradeTestActive = false
                self.mainWindowModel.olderMatrixReleases = []
                self.mainWindowModel.path = url.path
                self.saveCurrentPath()
                self.completeTorrServerTransfer()
                self.updateUI(for: self.processController.state)
                self.scheduleTorrServerUpdateCheck(clearingCurrentResult: true)
                self.showAlert(
                    title: self.texts.downloadDoneTitle,
                    message: self.texts.downloadDoneMessage
                )
                self.notificationController.send(
                    event: .torrServerUpdated,
                    title: self.texts.updateInstalledNotificationTitle,
                    body: self.texts.downloadDoneMessage
                )
            case .failure(let error):
                self.mainWindowModel.torrServerUpdateActivity = nil
                self.updateUI(for: self.processController.state)
                self.showAlert(
                    title: self.texts.downloadFailedTitle,
                    message: error.localizedDescription
                )
                self.notificationController.send(
                    event: .criticalError,
                    title: self.texts.errorNotificationTitle,
                    body: error.localizedDescription
                )
            }
        }
    }

    func checkForTorrServerUpdate() {
        guard !isDownloading, !popoverModel.isRestarting else { return }

        let path = executablePath
        torrServerUpdateCheckRevision += 1
        let revision = torrServerUpdateCheckRevision
        mainWindowModel.isCheckingForTorrServerUpdates = true

        Task { [weak self] in
            guard let self else { return }
            defer {
                if revision == self.torrServerUpdateCheckRevision {
                    self.mainWindowModel.isCheckingForTorrServerUpdates = false
                }
            }
            let installedVersion = await self.releaseChecker.installedVersion(
                executablePath: path
            )
            guard path == self.executablePath,
                  revision == self.torrServerUpdateCheckRevision else { return }

            self.mainWindowModel.torrServerVersion = installedVersion?.displayName
            guard let installedVersion else {
                self.mainWindowModel.torrServerUpdate = nil
                return
            }

            do {
                let update = try await self.releaseChecker.availableUpdate(
                    installedVersion: installedVersion
                )
                guard path == self.executablePath,
                      revision == self.torrServerUpdateCheckRevision else { return }
                if let update, TorrServerUpdatePolicy.shouldAutomaticallyInstall(
                    enabled: UserDefaults.standard.bool(forKey: autoUpdateTorrServerKey),
                    testingDowngrade: self.mainWindowModel.matrixDowngradeTestActive,
                    failedVersion: self.failedAutomaticTorrServerVersion,
                    latestVersion: update.latestVersion
                ) {
                    self.mainWindowModel.torrServerUpdate = nil
                    self.automaticallyInstallTorrServerUpdate(update)
                } else {
                    self.mainWindowModel.torrServerUpdate = update
                }
            } catch {
                // A temporary GitHub or network error must not interrupt normal use.
            }
        }
    }

    func scheduleTorrServerUpdateCheck(clearingCurrentResult: Bool = false) {
        torrServerUpdateWorkItem?.cancel()
        if clearingCurrentResult {
            mainWindowModel.torrServerVersion = nil
            mainWindowModel.torrServerUpdate = nil
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.checkForTorrServerUpdate()
        }
        torrServerUpdateWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: workItem)
    }

    func schedulePeriodicTorrServerUpdateChecks() {
        torrServerUpdateTimer?.invalidate()
        torrServerUpdateTimer = Timer.scheduledTimer(
            withTimeInterval: 6 * 60 * 60,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.checkForTorrServerUpdate()
            }
        }
    }

    private func automaticallyInstallTorrServerUpdate(
        _ update: TorrServerAvailableUpdate
    ) {
        guard !isDownloading, !popoverModel.isRestarting else { return }

        let previousPath = executablePath
        mainWindowModel.torrServerUpdate = nil
        beginTorrServerTransfer(
            kind: .update,
            targetVersion: update.latestVersion
        )

        downloader.downloadLatestDarwinArm64 { [weak self] progress in
            self?.updateTorrServerTransferProgress(progress)
        } completion: { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let url):
                self.finishAutomaticTorrServerUpdate(
                    at: url,
                    previousPath: previousPath,
                    update: update,
                    restartingServer: self.processController.isRunning
                )

            case .failure(let error):
                self.isDownloading = false
                self.mainWindowModel.torrServerUpdateActivity = nil
                self.mainWindowModel.torrServerUpdate = update
                self.updateUI(for: self.processController.state)
                self.notificationController.send(
                    event: .criticalError,
                    title: self.texts.errorNotificationTitle,
                    body: error.localizedDescription
                )
            }
        }
    }

    func installAvailableTorrServerUpdate() {
        guard let update = mainWindowModel.torrServerUpdate else { return }
        automaticallyInstallTorrServerUpdate(update)
    }

    private func finishAutomaticTorrServerUpdate(
        at url: URL,
        previousPath: String,
        update: TorrServerAvailableUpdate,
        restartingServer: Bool
    ) {
        if restartingServer {
            advanceTorrServerTransfer(to: .restarting, progress: 0.97)
        }
        isActivatingTorrServerUpdate = true
        Task {
            defer {
                isActivatingTorrServerUpdate = false
                isDownloading = false
                hasAnnouncedRunningState = processController.isRunning
                saveCurrentPath()
                updateUI(for: processController.state)
                scheduleTorrServerUpdateCheck(clearingCurrentResult: true)
            }
            let installer = TorrServerUpdateInstaller(
                stop: {
                    await withCheckedContinuation { continuation in
                        self.stopServerPreservingDownloads { continuation.resume() }
                    }
                },
                start: { path in
                    try self.processController.start(executablePath: path)
                    guard let pid = self.processController.runningPID else {
                        throw AppError("Не удалось запустить TorrServer.")
                    }
                    return pid
                },
                isRunning: { self.processController.runningPID == $0 },
                checkHealth: { try await self.nativeTorrServerAPI.checkHealth() }
            )
            do {
                try await installer.install(
                    executablePath: url.path,
                    previousPath: previousPath,
                    restartingServer: restartingServer,
                    selectPath: {
                        self.mainWindowModel.path = $0
                        self.loadedTorrServerSettings = nil
                        self.mainWindowModel.hasLoadedServerSettings = false
                    }
                )
                failedAutomaticTorrServerVersion = nil
                mainWindowModel.matrixDowngradeTestActive = false
                mainWindowModel.olderMatrixReleases = []
                mainWindowModel.torrServerUpdate = nil
                mainWindowModel.torrServerVersion = update.latestVersion
                completeTorrServerTransfer()
                notificationController.send(
                    event: .torrServerUpdated,
                    title: texts.updateInstalledNotificationTitle,
                    body: texts.downloadDoneMessage
                )
            } catch {
                failedAutomaticTorrServerVersion = update.latestVersion
                mainWindowModel.torrServerUpdateActivity = nil
                mainWindowModel.torrServerUpdate = update
                notificationController.send(
                    event: .criticalError,
                    title: texts.errorNotificationTitle,
                    body: error.localizedDescription
                )
                // Also surface rollback failures when system notifications are disabled.
                showAlert(title: texts.downloadFailedTitle, message: error.localizedDescription)
            }
        }
    }

    func beginTorrServerTransfer(
        kind: TorrServerUpdateActivity.Kind,
        targetVersion: String?
    ) {
        isDownloading = true
        mainWindowModel.torrServerUpdateActivity = TorrServerUpdateActivity(
            kind: kind,
            stage: .preparing,
            progress: 0.03,
            targetVersion: targetVersion
        )
        updateUI(for: processController.state)
    }

    func updateTorrServerTransferProgress(_ downloadProgress: Double) {
        guard let activity = mainWindowModel.torrServerUpdateActivity else { return }
        let isInstalling = downloadProgress >= 0.995
        mainWindowModel.torrServerUpdateActivity = TorrServerUpdateActivity(
            kind: activity.kind,
            stage: isInstalling ? .installing : .downloading,
            progress: isInstalling ? 0.93 : 0.06 + (downloadProgress * 0.84),
            targetVersion: activity.targetVersion
        )
    }

    func advanceTorrServerTransfer(
        to stage: TorrServerUpdateActivity.Stage,
        progress: Double
    ) {
        guard let activity = mainWindowModel.torrServerUpdateActivity else { return }
        mainWindowModel.torrServerUpdateActivity = TorrServerUpdateActivity(
            kind: activity.kind,
            stage: stage,
            progress: progress,
            targetVersion: activity.targetVersion
        )
    }

    func completeTorrServerTransfer() {
        guard let activity = mainWindowModel.torrServerUpdateActivity else { return }
        let completed = TorrServerUpdateActivity(
            kind: activity.kind,
            stage: .completed,
            progress: 1,
            targetVersion: activity.targetVersion
        )
        mainWindowModel.torrServerUpdateActivity = completed

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self,
                  self.mainWindowModel.torrServerUpdateActivity == completed else { return }
            self.mainWindowModel.torrServerUpdateActivity = nil
            self.updateUI(for: self.processController.state)
        }
    }

    @objc func startServer(_ sender: Any?) {
        connectToTorrServer(startIfAbsent: true, showErrors: true)
    }

    func connectToTorrServer(startIfAbsent: Bool, showErrors: Bool = false) {
        guard !processController.isAvailable, !isCheckingBackendBeforeStart else { return }
        isCheckingBackendBeforeStart = true
        Task {
            defer { isCheckingBackendBeforeStart = false }
            if let version = try? await nativeTorrServerAPI.healthVersion() {
                processController.attach(to: version)
                return
            }
            guard !isPreparingForTermination else { return }
            if TorrServerProcessController.isPortOccupied() {
                TorrServerLocalLog.shared.record(.portCheck, error: TorrServerBackendError.portOccupied, event: .portInUse)
                let message = currentLanguage == .russian
                    ? "Порт 8090 занят, а MatriX API не отвечает. Откройте Web UI или остановите другой сервер и повторите запуск."
                    : "Port 8090 is in use and the MatriX API did not respond. Open the Web UI or stop the other server and try again."
                mainWindowModel.serverConnectionIssue = message
                if showErrors { showAlert(title: texts.startFailedTitle, message: message) }
                return
            }
            guard startIfAbsent, !isDownloading, !isActivatingTorrServerUpdate else { return }
            guard hasExecutablePath else {
                if showErrors {
                    showAlert(title: texts.chooseTorrServerAlertTitle, message: texts.chooseTorrServerAlertMessage)
                }
                return
            }

            clearServerConnectionIssue()
            saveCurrentPath()
            do {
                try processController.start(executablePath: executablePath)
            } catch {
                if showErrors { showAlert(title: texts.startFailedTitle, message: error.localizedDescription) }
            }
        }
    }

    @objc func stopServer(_ sender: Any?) {
        stopServerPreservingDownloads()
    }

    func stopServerPreservingDownloads(completion: @escaping () -> Void = {}) {
        offlineDownloadManager.prepareForInterruption { [weak self] in
            guard let self else { completion(); return }
            self.processController.stop(completion: completion)
        }
    }

    @objc func openWebUI(_ sender: Any?) {
        NSWorkspace.shared.open(webUIURL)
    }

    @objc func addTorrentFromMenu(_ sender: Any?) {
        ensureWindowForCommand()
        mainWindowModel.selectedSection = .library
        libraryModel.chooseTorrentFiles(language: currentLanguage)
    }

    @objc func addMagnetFromMenu(_ sender: Any?) {
        ensureWindowForCommand()
        mainWindowModel.selectedSection = .library
        libraryModel.showsMagnetSheet = true
    }

    @objc func focusSearchFromMenu(_ sender: Any?) {
        guard window?.attachedSheet == nil else { return }
        ensureWindowForCommand()
        mainWindowModel.searchFocusRevision &+= 1
    }

    func ensureWindowForCommand() {
        if window == nil {
            buildWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    @objc func showMainWindow(_ sender: Any?) {
        ensureWindowForCommand()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLoginController.setEnabled(enabled)
        } catch {
            showAlert(
                title: texts.launchAtLoginFailedTitle,
                message: error.localizedDescription
            )
        }
        updateUI(for: processController.state)
    }

    func setAutoStartServer(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoStartServerKey)
        updateUI(for: processController.state)
    }

    func setAutoUpdateTorrServer(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoUpdateTorrServerKey)
        mainWindowModel.autoUpdateTorrServer = enabled

        if enabled, let update = mainWindowModel.torrServerUpdate {
            mainWindowModel.torrServerUpdate = nil
            automaticallyInstallTorrServerUpdate(update)
        } else if enabled {
            scheduleTorrServerUpdateCheck(clearingCurrentResult: true)
        }
    }

    func setMenuBarPreferences(_ preferences: MenuBarPreferences) {
        var normalized = preferences
        normalized.sectionOrder = MenuBarPreferences.normalizedOrder(
            preferences.sectionOrder
        )

        if !normalized.isIconVisible && NSApp.activationPolicy() == .accessory {
            guard applyActivationPolicy(hideDockIcon: false, keepingWindowVisible: true) else {
                mainWindowModel.menuBarPreferences = menuBarPreferencesStore.load()
                showDockModeError()
                return
            }
            UserDefaults.standard.set(false, forKey: hideDockIconKey)
        }

        menuBarPreferencesStore.save(normalized)
        mainWindowModel.menuBarPreferences = normalized
        popoverModel.preferences = normalized
        if !normalized.showsCache { cancelMenuBarCacheRefresh() }
        if statusPopover?.isShown == true { refreshPopoverMaterial() }
        statusItem?.isVisible = normalized.isIconVisible
        if !normalized.showsQRCode {
            popoverModel.showsQRCode = false
        }
        refreshSpeedDisplay()
        synchronizePopoverLayout()
    }

    func setHideDockIcon(_ enabled: Bool) {
        if enabled && !mainWindowModel.menuBarPreferences.isIconVisible {
            var preferences = mainWindowModel.menuBarPreferences
            preferences.isIconVisible = true
            setMenuBarPreferences(preferences)
        }
        if applyActivationPolicy(hideDockIcon: enabled, keepingWindowVisible: true) {
            UserDefaults.standard.set(enabled, forKey: hideDockIconKey)
        } else {
            showDockModeError()
        }
        updateUI(for: processController.state)
    }

    private func showDockModeError() {
        let isRussian = currentLanguage == .russian
        showAlert(
            title: isRussian ? "Не удалось изменить режим Dock" : "Could not change Dock mode",
            message: isRussian
                ? "macOS не применила запрошенный режим. Попробуйте переключить его ещё раз."
                : "macOS did not apply the requested mode. Try switching it again."
        )
    }

    func setLanguage(_ language: AppLanguage) {
        let shouldRefreshDiagnostics = mainWindowModel.isRunningDiagnostics
            || mainWindowModel.portDiagnostic.kind != .idle
            || mainWindowModel.processDiagnostic.kind != .idle
            || mainWindowModel.executableDiagnostic.kind != .idle

        diagnosticsRevision &+= 1
        currentLanguage = language
        mainWindowModel.isRunningDiagnostics = false
        mainWindowModel.isStoppingExternalProcesses = false
        mainWindowModel.portDiagnostic = .idle
        mainWindowModel.processDiagnostic = .idle
        mainWindowModel.processScan = .empty
        mainWindowModel.executableDiagnostic = .idle
        mainWindowModel.latestDiagnostic = .idle
        applyLanguage()
        updateUI(for: processController.state)
        updatePopoverMaterial(with: currentTorrents)

        if shouldRefreshDiagnostics {
            runFullDiagnostics()
        }
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        guard !isNotificationAuthorizationPending else { return }

        mainWindowModel.notificationsEnabled = enabled
        mainWindowModel.notificationsAuthorizationPending = enabled
        isNotificationAuthorizationPending = enabled
        notificationController.setEnabled(enabled) { [weak self] enabledInApp, shouldOpenSettings in
            guard let self else { return }
            self.isNotificationAuthorizationPending = false
            self.mainWindowModel.notificationsAuthorizationPending = false
            self.mainWindowModel.notificationsEnabled = enabledInApp

            if enabled && shouldOpenSettings {
                self.openNotificationSettings()
            }
        }
    }

    func setNotificationPreferences(_ preferences: AppNotificationPreferences) {
        notificationController.setPreferences(preferences)
        mainWindowModel.notificationPreferences = preferences
    }

    func openNotificationSettings() {
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? productionBundleIdentifier
        let destinations = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleIdentifier)",
            "x-apple.systempreferences:com.apple.preference.notifications"
        ]

        for destination in destinations {
            guard let url = URL(string: destination) else { continue }
            if NSWorkspace.shared.open(url) { return }
        }
    }

    func setSpeedDisplayUnit(_ unit: SpeedDisplayUnit) {
        UserDefaults.standard.set(unit.rawValue, forKey: speedDisplayUnitKey)
        mainWindowModel.speedUnit = unit
        refreshSpeedDisplay()
    }

    func setShowsOfflineSection(_ visible: Bool) {
        UserDefaults.standard.set(visible, forKey: showsOfflineSectionKey)
        mainWindowModel.showsOfflineSection = visible
        if !visible, mainWindowModel.selectedSection == .offline {
            mainWindowModel.selectedSection = .library
        }
    }

    func setMetadataSource(_ source: MetadataSourceMode) {
        do {
            try metadataSettings.save(selectedSource: source)
            mainWindowModel.metadataSource = source
            libraryModel.metadataConfigurationChanged()
        } catch {
            showAlert(title: "Metadata", message: error.localizedDescription)
            mainWindowModel.metadataSource = metadataSettings.settings.selectedSource
        }
    }

    func setAniListEnabled(_ enabled: Bool) {
        do {
            try metadataSettings.save(aniListEnabled: enabled)
            mainWindowModel.aniListEnabled = enabled
            libraryModel.metadataConfigurationChanged()
        } catch {
            showAlert(title: "AniList", message: error.localizedDescription)
            mainWindowModel.aniListEnabled = metadataSettings.settings.aniListEnabled
        }
    }

    func setMetadataAPIKeyMode(_ mode: MetadataAPIKeyMode) {
        mainWindowModel.metadataKeysDiagnostic = .idle
        do {
            try metadataSettings.save(apiKeyMode: mode)
            mainWindowModel.metadataAPIKeyMode = mode
            libraryModel.metadataConfigurationChanged()
        } catch {
            showAlert(title: "Metadata", message: error.localizedDescription)
            mainWindowModel.metadataAPIKeyMode = metadataSettings.settings.apiKeyMode
        }
    }

    func setCombinedMetadataOrder(_ providers: [MetadataProvider]) {
        do {
            try metadataSettings.save(combinedOrder: providers)
            mainWindowModel.combinedMetadataOrder = metadataSettings.settings.combinedOrder
            libraryModel.metadataConfigurationChanged()
        } catch {
            showAlert(title: "Metadata", message: error.localizedDescription)
            mainWindowModel.combinedMetadataOrder = metadataSettings.settings.combinedOrder
        }
    }

    func setMetadataAPIKey(_ value: String, provider: MetadataProvider) {
        mainWindowModel.metadataAPIKeyTestStates[provider] = .idle
        mainWindowModel.metadataKeysDiagnostic = .idle
        do {
            try metadataSettings.save(apiKey: value, for: provider)
            let settings = metadataSettings.settings
            mainWindowModel.tmdbAPIKey = settings.tmdbAPIKey
            mainWindowModel.omdbAPIKey = settings.omdbAPIKey
            mainWindowModel.kinopoiskAPIKey = settings.kinopoiskAPIKey
            libraryModel.metadataConfigurationChanged(affectedProvider: provider)
        } catch {
            showAlert(title: provider.displayName, message: error.localizedDescription)
            let settings = metadataSettings.settings
            mainWindowModel.tmdbAPIKey = settings.tmdbAPIKey
            mainWindowModel.omdbAPIKey = settings.omdbAPIKey
            mainWindowModel.kinopoiskAPIKey = settings.kinopoiskAPIKey
        }
    }

    func testMetadataAPIKey(_ value: String, provider: MetadataProvider) {
        let apiKey = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            mainWindowModel.metadataAPIKeyTestStates[provider] = .invalid
            return
        }
        guard mainWindowModel.metadataAPIKeyTestStates[provider] != .testing else {
            return
        }

        mainWindowModel.metadataAPIKeyTestStates[provider] = .testing
        Task { [weak self] in
            guard let self else { return }
            let result = await metadataAPIKeyValidator.validate(
                provider: provider,
                apiKey: apiKey
            )
            guard !Task.isCancelled else { return }
            guard currentMetadataAPIKey(for: provider)
                .trimmingCharacters(in: .whitespacesAndNewlines) == apiKey else {
                return
            }

            switch result {
            case .valid:
                mainWindowModel.metadataAPIKeyTestStates[provider] = .valid
            case .invalid:
                mainWindowModel.metadataAPIKeyTestStates[provider] = .invalid
            case .rateLimited:
                mainWindowModel.metadataAPIKeyTestStates[provider] = .rateLimited
            case .unavailable:
                mainWindowModel.metadataAPIKeyTestStates[provider] = .unavailable
            }
        }
    }

    func testAllMetadataAPIKeys() {
        guard !mainWindowModel.isTestingAllMetadataAPIKeys else { return }

        mainWindowModel.isTestingAllMetadataAPIKeys = true
        mainWindowModel.metadataKeysDiagnostic = DiagnosticResult(kind: .checking, message: "")
        let providers = MetadataProvider.apiKeyProviders
        for provider in providers {
            mainWindowModel.metadataAPIKeyTestStates[provider] = .testing
        }

        Task { [weak self] in
            guard let self else { return }
            var results: [MetadataProvider: MetadataAPIKeyValidationResult] = [:]

            for provider in providers {
                let apiKey = self.metadataSettings.activeAPIKey(for: provider)
                results[provider] = await self.metadataAPIKeyValidator.validate(
                    provider: provider,
                    apiKey: apiKey
                )
            }

            for provider in providers {
                switch results[provider] ?? .unavailable {
                case .valid:
                    self.mainWindowModel.metadataAPIKeyTestStates[provider] = .valid
                case .invalid:
                    self.mainWindowModel.metadataAPIKeyTestStates[provider] = .invalid
                case .rateLimited:
                    self.mainWindowModel.metadataAPIKeyTestStates[provider] = .rateLimited
                case .unavailable:
                    self.mainWindowModel.metadataAPIKeyTestStates[provider] = .unavailable
                }
            }

            let acceptedCount = results.values.filter {
                $0 == .valid || $0 == .rateLimited
            }.count
            let hasInvalidKey = results.values.contains(.invalid)
            let hasUnavailableProvider = results.values.contains(.unavailable)
            let language = self.currentLanguage
            let result = DiagnosticResult(
                kind: hasInvalidKey
                    ? .failure
                    : (hasUnavailableProvider || acceptedCount < providers.count
                        ? .warning
                        : .success),
                message: language == .russian
                    ? "Проверено ключей: \(acceptedCount) из \(providers.count)."
                    : "API keys accepted: \(acceptedCount) of \(providers.count)."
            )
            self.mainWindowModel.metadataKeysDiagnostic = result
            self.mainWindowModel.latestDiagnostic = result
            self.mainWindowModel.isTestingAllMetadataAPIKeys = false
        }
    }

    private func currentMetadataAPIKey(for provider: MetadataProvider) -> String {
        switch provider {
        case .tmdb:
            return mainWindowModel.tmdbAPIKey
        case .omdb:
            return mainWindowModel.omdbAPIKey
        case .kinopoisk:
            return mainWindowModel.kinopoiskAPIKey
        case .anilist:
            return ""
        }
    }

    func setOverviewTranslationMode(_ mode: OverviewTranslationMode) {
        do {
            try metadataSettings.save(overviewTranslationMode: mode)
            mainWindowModel.overviewTranslationMode = mode
        } catch {
            showAlert(title: "Metadata", message: error.localizedDescription)
            mainWindowModel.overviewTranslationMode = metadataSettings.settings.overviewTranslationMode
        }
    }

    @objc func showAboutPanel(_ sender: Any?) {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "2.7.0"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "40"
        let credits = NSAttributedString(
            string: texts.aboutCredits,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )

        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "TorrServer",
            .applicationVersion: "\(version) (\(build))",
            .credits: credits
        ])
    }

    var executablePath: String {
        mainWindowModel.path.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasExecutablePath: Bool {
        !executablePath.isEmpty
    }

    var isSpeedDisplayEnabled: Bool {
        mainWindowModel.menuBarPreferences.showsSpeed
    }

    var currentSpeedDisplayUnit: SpeedDisplayUnit {
        guard
            let rawValue = UserDefaults.standard.string(forKey: speedDisplayUnitKey),
            let unit = SpeedDisplayUnit(rawValue: rawValue)
        else {
            return .automatic
        }
        return unit
    }

    var currentLanguage: AppLanguage {
        get {
            if let rawValue = UserDefaults.standard.string(forKey: languageKey),
               let language = AppLanguage(rawValue: rawValue) {
                return language
            }
            return .systemDefault
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: languageKey)
        }
    }

    var texts: Texts {
        Texts(language: currentLanguage)
    }

    func registerDefaultSettings() {
        AppNotificationPreferences.registerDefaults()
        UserDefaults.standard.register(defaults: [
            showSpeedInMenuBarKey: true,
            hideDockIconKey: false,
            notificationsEnabledKey: false,
            showsOfflineSectionKey: false,
            autoUpdateTorrServerKey: false,
            speedDisplayUnitKey: SpeedDisplayUnit.automatic.rawValue
        ])
    }

    @discardableResult
    func applyActivationPolicy(hideDockIcon: Bool? = nil, keepingWindowVisible: Bool = false) -> Bool {
        let shouldHideDockIcon = hideDockIcon ?? UserDefaults.standard.bool(forKey: hideDockIconKey)
        let policy: NSApplication.ActivationPolicy = shouldHideDockIcon ? .accessory : .regular
        if NSApp.activationPolicy() != policy {
            let windowToKeep = (keepingWindowVisible && NSApp.isActive) ? NSApp.keyWindow : nil
            if NSApp.setActivationPolicy(policy),
               let windowToKeep, windowToKeep === window || windowToKeep === settingsWindow,
               !windowToKeep.isMiniaturized {
                windowToKeep.makeKeyAndOrderFront(nil)
            }
        }
        let actualPolicy = NSApp.activationPolicy()
        mainWindowModel.hideDockIcon = actualPolicy == .accessory
        return actualPolicy == policy
    }
}
