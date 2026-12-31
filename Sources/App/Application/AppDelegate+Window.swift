import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
extension AppDelegate {
    func buildWindow() {
        let availableFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let initialFrame = availableFrame.insetBy(
            dx: availableFrame.width / 8,
            dy: availableFrame.height / 8
        )
        window = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "TorrServer"
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true

        mainWindowModel.path = initialExecutablePath()
        mainWindowModel.language = currentLanguage
        mainWindowModel.menuBarPreferences = menuBarPreferencesStore.load()
        mainWindowModel.showsOfflineSection = UserDefaults.standard.bool(forKey: showsOfflineSectionKey)
        let metadataProviderSettings = metadataSettings.settings
        mainWindowModel.metadataSource = metadataProviderSettings.selectedSource
        mainWindowModel.aniListEnabled = metadataProviderSettings.aniListEnabled
        mainWindowModel.metadataAPIKeyMode = metadataProviderSettings.apiKeyMode
        mainWindowModel.combinedMetadataOrder = metadataProviderSettings.combinedOrder
        mainWindowModel.tmdbAPIKey = metadataProviderSettings.tmdbAPIKey
        mainWindowModel.omdbAPIKey = metadataProviderSettings.omdbAPIKey
        mainWindowModel.kinopoiskAPIKey = metadataProviderSettings.kinopoiskAPIKey
        mainWindowModel.overviewTranslationMode = metadataProviderSettings.overviewTranslationMode
        mainWindowModel.onPathChanged = { [weak self] _ in
            guard let self else { return }
            self.saveCurrentPath()
            self.updateUI(for: self.processController.state)
            self.scheduleTorrServerUpdateCheck(clearingCurrentResult: true)
        }
        mainWindowModel.onChoose = { [weak self] in self?.chooseExecutable(nil) }
        mainWindowModel.onDownload = { [weak self] in self?.downloadLatestTorrServer(nil) }
        mainWindowModel.onCheckForTorrServerUpdates = { [weak self] in self?.checkForTorrServerUpdate() }
        mainWindowModel.onInstallTorrServerUpdate = { [weak self] in
            self?.installAvailableTorrServerUpdate()
        }
        mainWindowModel.onStart = { [weak self] in self?.startServer(nil) }
        mainWindowModel.onStop = { [weak self] in self?.stopServer(nil) }
        mainWindowModel.onOpenContacts = {
            NSWorkspace.shared.open(contactsURL)
        }
        mainWindowModel.onOpenWeb = { [weak self] in self?.openWebUI(nil) }
        mainWindowModel.onLaunchAtLoginChanged = { [weak self] enabled in
            self?.setLaunchAtLogin(enabled)
        }
        mainWindowModel.onAutoStartChanged = { [weak self] enabled in
            self?.setAutoStartServer(enabled)
        }
        mainWindowModel.onAutoUpdateTorrServerChanged = { [weak self] enabled in
            self?.setAutoUpdateTorrServer(enabled)
        }
        appUpdateController.bind(to: mainWindowModel)
        mainWindowModel.telemetryEnabled = telemetryController.isEnabled
        mainWindowModel.onTelemetryChanged = { [weak self] enabled in
            self?.telemetryController.setEnabled(enabled)
        }
        mainWindowModel.onMenuBarPreferencesChanged = { [weak self] preferences in
            self?.setMenuBarPreferences(preferences)
        }
        mainWindowModel.onHideDockIconChanged = { [weak self] enabled in
            self?.setHideDockIcon(enabled)
        }
        mainWindowModel.onNotificationsChanged = { [weak self] enabled in
            self?.setNotificationsEnabled(enabled)
        }
        mainWindowModel.onRefreshNotificationStatus = { [weak self] in self?.refreshNotificationStatus() }
        mainWindowModel.onOpenNotificationSettings = { [weak self] in self?.openNotificationSettings() }
        mainWindowModel.onPreviewWhatsNew = { [weak self] in
            guard let self, self.mainWindowModel.developerMenuEnabled else { return }
            self.whatsNewController.preview(languageCode: self.currentLanguage.rawValue, relativeTo: self.settingsWindow ?? self.window)
        }
        mainWindowModel.onLoadOlderMatrixReleases = { [weak self] in self?.loadOlderMatrixReleases() }
        mainWindowModel.onDowngradeMatrix = { [weak self] release in self?.downgradeMatrix(to: release) }
        mainWindowModel.onResumeMatrixUpdates = { [weak self] in self?.resumeMatrixAutomaticUpdates() }
        mainWindowModel.onSendTestNotification = { [weak self] event in self?.sendTestNotification(event) }
        mainWindowModel.onNotificationPreferencesChanged = { [weak self] preferences in
            self?.setNotificationPreferences(preferences)
        }
        mainWindowModel.onConfigureSearch = { [weak self] in
            guard let self else { return }
            self.ensureWindowForCommand()
            self.mainWindowModel.selectedSection = .search
            self.searchModel.showsSettings = true
        }
        mainWindowModel.onShowsOfflineSectionChanged = { [weak self] visible in
            self?.setShowsOfflineSection(visible)
        }
        mainWindowModel.onOpenOfflinePreview = { [weak self] in
            guard let self, self.mainWindowModel.developerMenuEnabled else { return }
            self.setShowsOfflineSection(true)
            self.mainWindowModel.selectedSection = .offline
            self.ensureWindowForCommand()
        }
        mainWindowModel.onMetadataSourceChanged = { [weak self] source in
            self?.setMetadataSource(source)
        }
        mainWindowModel.onAniListEnabledChanged = { [weak self] enabled in
            self?.setAniListEnabled(enabled)
        }
        mainWindowModel.onMetadataAPIKeyModeChanged = { [weak self] mode in
            self?.setMetadataAPIKeyMode(mode)
        }
        mainWindowModel.onCombinedMetadataOrderChanged = { [weak self] providers in
            self?.setCombinedMetadataOrder(providers)
        }
        mainWindowModel.onMetadataAPIKeyChanged = { [weak self] provider, value in
            self?.setMetadataAPIKey(value, provider: provider)
        }
        mainWindowModel.onTestMetadataAPIKey = { [weak self] provider, value in
            self?.testMetadataAPIKey(value, provider: provider)
        }
        mainWindowModel.onTestAllMetadataAPIKeys = { [weak self] in
            self?.testAllMetadataAPIKeys()
        }
        mainWindowModel.onOverviewTranslationModeChanged = { [weak self] mode in
            self?.setOverviewTranslationMode(mode)
        }
        mainWindowModel.onSpeedUnitChanged = { [weak self] unit in
            self?.setSpeedDisplayUnit(unit)
        }
        mainWindowModel.onLanguageChanged = { [weak self] language in
            self?.setLanguage(language)
        }
        mainWindowModel.onOpenSettings = { [weak self] category in
            self?.showSettingsWindow(category: category)
        }
        mainWindowModel.onOpenIINADownload = {
            NSWorkspace.shared.open(iinaDownloadURL)
        }
        mainWindowModel.onOpenVLCDownload = {
            NSWorkspace.shared.open(vlcDownloadURL)
        }
        mainWindowModel.onOpenInfuseDownload = {
            guard let url = ExternalPlayerChoice.infuse.downloadURL else { return }
            NSWorkspace.shared.open(url)
        }
        mainWindowModel.onSelectPlayer = { [weak self] choice in
            guard let self else { return }
            self.libraryModel.setPlayer(choice, language: self.currentLanguage)
            self.refreshPlayerAvailability()
        }
        libraryModel.onPlayerChanged = { [weak self] _ in
            self?.refreshPlayerAvailability()
        }
        libraryModel.onServerConnectionIssueChanged = { [weak self] issue in
            self?.handleServerConnectionIssue(issue)
        }
        mainWindowModel.onRefreshStorage = { [weak self] in
            self?.refreshStorage()
        }
        mainWindowModel.onClearCache = { [weak self] in
            self?.clearTorrServerCache()
        }
        mainWindowModel.onCheckPort = { [weak self] in
            self?.checkTorrServerPort()
        }
        mainWindowModel.onFindTorrServer = { [weak self] in
            self?.findOtherTorrServerProcesses()
        }
        mainWindowModel.onRunFullDiagnostics = { [weak self] in
            self?.runFullDiagnostics()
        }
        mainWindowModel.onStopExternalProcesses = { [weak self] in
            self?.stopExternalTorrServerProcesses()
        }
        mainWindowModel.onCheckExecutable = { [weak self] in
            self?.checkTorrServerExecutable()
        }
        mainWindowModel.onCopyDiagnosticReport = { [weak self] in
            self?.copyDiagnosticReport()
        }
        mainWindowModel.onSaveDiagnosticReport = { [weak self] in
            self?.saveDiagnosticReport()
        }
        mainWindowModel.onLoadServerSettings = { [weak self] in
            self?.loadTorrServerSettings()
        }
        mainWindowModel.onSaveServerSettings = { [weak self] in
            self?.saveTorrServerSettings()
        }
        mainWindowModel.onChooseServerCacheFolder = { [weak self] in
            self?.chooseServerCacheFolder()
        }
        searchModel.onTorrentAdded = { [weak self] hash, context in
            guard let self else { return }
            if let context { self.libraryModel.linkCatalogMetadata(context, to: hash) }
            self.libraryModel.refresh(selectingHash: hash)
        }

        let hostingView = NSHostingView(
            rootView: ApplicationRootView(
                mainModel: mainWindowModel,
                libraryModel: libraryModel,
                searchModel: searchModel
            )
        )
        // SwiftUI supplies the minimum; AppKit owns the resizable window frame.
        hostingView.sizingOptions = [.minSize]
        window.contentView = hostingView
        Self.configureMainWindowFrame(window)
    }

    static func configureMainWindowFrame(_ window: NSWindow, frameName: String = "TorrServeMainWindow") {
        let minimumSize = ApplicationRootView.minimumContentSize
        window.contentMinSize = minimumSize
        let restored = window.setFrameUsingName(frameName)
        let contentSize = window.contentRect(forFrameRect: window.frame).size
        if contentSize.width < minimumSize.width || contentSize.height < minimumSize.height {
            window.setContentSize(NSSize(width: max(contentSize.width, minimumSize.width),
                                         height: max(contentSize.height, minimumSize.height)))
            window.center()
        } else if !restored {
            window.center()
        }
        window.setFrameAutosaveName(frameName)
    }

    @objc func showSettingsWindow(_ sender: Any?) {
        showSettingsWindow(category: .general)
    }

    func showSettingsWindow(category: SettingsCategory) {
        settingsNavigationModel.selectedCategory = category

        if settingsWindow == nil {
            buildSettingsWindow()
        }

        if category == .server {
            loadTorrServerSettings()
            scheduleTorrServerUpdateCheck()
        }

        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func buildSettingsWindow() {
        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 850, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        settingsWindow.title = currentLanguage == .russian ? "Настройки" : "Settings"
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.titlebarAppearsTransparent = true
        settingsWindow.titleVisibility = .hidden
        settingsWindow.titlebarSeparatorStyle = .none
        settingsWindow.toolbarStyle = .unified
        settingsWindow.tabbingMode = .disallowed
        settingsWindow.backgroundColor = SettingsVisualStyle.windowBackgroundNSColor
        settingsWindow.isOpaque = false
        settingsWindow.hasShadow = true
        settingsWindow.contentMinSize = NSSize(width: 780, height: 540)
        settingsWindow.setContentSize(NSSize(width: 850, height: 620))
        settingsWindow.setFrameAutosaveName("TorrServeNativeSettingsWindow")

        settingsWindow.contentView = NSHostingView(
            rootView: SettingsWindowView(
                model: mainWindowModel,
                offlineDownloadManager: libraryModel.offlineDownloadManager,
                navigation: settingsNavigationModel
            )
        )

        if !settingsWindow.setFrameUsingName("TorrServeNativeSettingsWindow") {
            settingsWindow.center()
        }
        self.settingsWindow = settingsWindow
    }

    func buildMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let aboutItem = appMenu.addItem(
            withTitle: texts.about,
            action: #selector(showAboutPanel(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = self
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(
            withTitle: currentLanguage == .russian ? "Настройки…" : "Settings…",
            action: #selector(showSettingsWindow(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = [.command]
        let developerItem = NSMenuItem(
            title: mainWindowModel.developerMenuEnabled ? "Hide Developer Menu" : "Show Developer Menu",
            action: #selector(toggleDeveloperMenu(_:)),
            keyEquivalent: ""
        )
        developerItem.target = self
        developerItem.state = mainWindowModel.developerMenuEnabled ? .on : .off
        appMenu.addItem(developerItem)
        appMenu.addItem(.separator())
        let checkForUpdatesItem = appMenu.addItem(
            withTitle: currentLanguage == .russian
                ? "Проверить обновления…"
                : "Check for Updates…",
            action: #selector(AppUpdateController.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        checkForUpdatesItem.target = appUpdateController
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: texts.quit,
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem(
            title: currentLanguage == .russian ? "Файл" : "File",
            action: nil,
            keyEquivalent: ""
        )
        let fileMenu = NSMenu(title: fileMenuItem.title)

        addShortcut(.addTorrent, action: #selector(addTorrentFromMenu(_:)), to: fileMenu)

        addShortcut(.addMagnet, action: #selector(addMagnetFromMenu(_:)), to: fileMenu)

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem(
            title: texts.edit,
            action: nil,
            keyEquivalent: ""
        )
        let editMenu = NSMenu(title: texts.edit)

        let undoItem = editMenu.addItem(
            withTitle: texts.undo,
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        undoItem.keyEquivalentModifierMask = [.command]

        let redoItem = editMenu.addItem(
            withTitle: texts.redo,
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]

        editMenu.addItem(.separator())

        let cutItem = editMenu.addItem(
            withTitle: texts.cut,
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        cutItem.keyEquivalentModifierMask = [.command]

        let copyItem = editMenu.addItem(
            withTitle: texts.copy,
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        copyItem.keyEquivalentModifierMask = [.command]

        let pasteItem = editMenu.addItem(
            withTitle: texts.paste,
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        pasteItem.keyEquivalentModifierMask = [.command]

        editMenu.addItem(.separator())

        let selectAllItem = editMenu.addItem(
            withTitle: texts.selectAll,
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        selectAllItem.keyEquivalentModifierMask = [.command]

        addShortcut(.deselectAll, action: #selector(deselectLibraryItems(_:)), to: editMenu)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let navigateMenuItem = NSMenuItem(
            title: currentLanguage == .russian ? "Навигация" : "Navigate",
            action: nil,
            keyEquivalent: ""
        )
        let navigateMenu = NSMenu(title: navigateMenuItem.title)
        addShortcut(.library, action: #selector(showLibraryFromMenu(_:)), to: navigateMenu)
        addShortcut(.search, action: #selector(showSearchFromMenu(_:)), to: navigateMenu)
        navigateMenu.addItem(.separator())
        addShortcut(.focusSearch, action: #selector(focusSearchFromMenu(_:)), to: navigateMenu)
        addShortcut(.refresh, action: #selector(refreshCurrentPage(_:)), to: navigateMenu)
        navigateMenuItem.submenu = navigateMenu
        mainMenu.addItem(navigateMenuItem)

        let viewMenuItem = NSMenuItem(title: currentLanguage == .russian ? "Вид" : "View", action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: viewMenuItem.title)
        addShortcut(.list, action: #selector(showLibraryList(_:)), to: viewMenu)
        addShortcut(.posters, action: #selector(showLibraryPosters(_:)), to: viewMenu)
        addShortcut(.cards, action: #selector(showLibraryCards(_:)), to: viewMenu)
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        let helpItem = NSMenuItem(title: currentLanguage == .russian ? "Справка" : "Help", action: nil, keyEquivalent: "")
        let helpMenu = NSMenu(title: helpItem.title)
        addShortcut(.shortcuts, action: #selector(showKeyboardShortcuts(_:)), to: helpMenu)
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)

        NSApp.mainMenu = mainMenu
    }
    private func addShortcut(_ shortcut: AppKeyboardShortcut, action: Selector, to menu: NSMenu) {
        let item = menu.addItem(withTitle: shortcut.title(language: currentLanguage), action: action, keyEquivalent: shortcut.keyEquivalent)
        item.keyEquivalentModifierMask = shortcut.modifiers
        item.target = self
    }

}
