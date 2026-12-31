import AppKit
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

@main
struct MenuBarUIChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.finishLaunching()
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard condition() else { fatalError(message) }
        }
        func pump(_ seconds: TimeInterval = 0.38) {
            let deadline = Date().addingTimeInterval(seconds)
            repeat {
                while let event = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            } while Date() < deadline
        }
        func descendants(_ root: NSView) -> [NSView] {
            [root] + root.subviews.flatMap { descendants($0) }
        }
        func sharesAnchor(_ first: NSRect, _ second: NSRect) -> Bool {
            abs(first.midX - second.midX) < 1 && abs(first.maxY - second.maxY) < 1
        }
        func surfaceFrame(_ controller: MenuBarPopoverController) -> NSRect {
            guard let container = controller.window.contentView, let surface = container.subviews.first else {
                fatalError("Popover surface missing")
            }
            return controller.window.convertToScreen(container.convert(surface.frame, to: nil))
        }
        var activationAnchor: NSView?
        func activate(_ controller: MenuBarPopoverController) {
            if controller.isShown && controller.window.isKeyWindow && controller.window.alphaValue == 1 { return }
            controller.synchronizeLayout()
            NSApp.activate(ignoringOtherApps: true)
            let deadline = Date().addingTimeInterval(5)
            repeat {
                if !controller.isShown, let activationAnchor {
                    controller.show(relativeTo: activationAnchor)
                } else if !controller.window.isKeyWindow {
                    controller.window.makeKeyAndOrderFront(nil)
                }
                pump(0.05)
                if controller.isShown && controller.window.isKeyWindow && controller.window.alphaValue == 1 { return }
            } while Date() < deadline
            fatalError("Native mouse checks require an active menu window after its animation")
        }
        // Exercise real hit testing and button tracking at the approved layout's
        // control centers, without requiring Accessibility permission on CI.
        func click(x: CGFloat, y: CGFloat, in controller: MenuBarPopoverController) {
            activate(controller)
            let shell = controller.window.contentView!
            let point = shell.convert(NSPoint(x: x, y: y), to: nil)
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: controller.window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0)!
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: controller.window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
            NSApp.postEvent(up, atStart: false)
            controller.window.sendEvent(down)
            pump()
        }

        let screen = NSScreen.main!
        // Leave enough height for the collapsed menu while exercising the scaled QR layout.
        let anchorY = min(screen.visibleFrame.maxY - 40, screen.visibleFrame.minY + 650)
        let parent = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX - 300,
            y: anchorY, width: 600, height: 30),
            styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let anchor = NSButton(frame: NSRect(x: 280, y: 4, width: 32, height: 22))
        activationAnchor = anchor
        parent.contentView!.addSubview(anchor)
        parent.orderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pump()
        defer { parent.close() }

        let model = MenuBarPopoverModel()
        model.language = .russian
        model.statusText = "Сервер запущен"
        model.statusKind = .running
        model.isRunning = true
        model.canStop = true
        model.activeTitle = "Дюна: Часть вторая (2024)"
        model.materialIsActive = true
        model.activeSizeText = "24,8 ГБ"
        model.bufferProgress = 0.68
        model.seeders = 42
        model.peers = 8
        model.speedText = "12,4 МБ/с"
        model.speedSamples = [2, 2.4, 2.1, 4, 3.7, 5, 4.7, 6, 5.2, 7, 8, 7.4, 9, 8.3, 10, 9.1, 11, 10.4, 9.8, 12, 11.4, 12.4]
        model.webUIAddress = "http://192.168.1.42:8090"
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(model.webUIAddress.utf8)
        let qrOutput = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let qr = CIContext().createCGImage(qrOutput, from: qrOutput.extent)!
        model.qrImage = NSImage(cgImage: qr, size: NSSize(width: 180, height: 180))
        let controller = MenuBarPopoverController(model: model, reduceMotion: { false })
        var closed = 0
        controller.onClose = { closed += 1 }
        let root = controller.window.contentView!
        func snapshot(_ name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["MENU_BAR_SNAPSHOT_DIR"] else { return }
            let target = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            root.layoutSubtreeIfNeeded()
            let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: target.appendingPathComponent("menu-bar-\(name).png"))
        }
        controller.show(relativeTo: anchor)
        let openingFrame = surfaceFrame(controller)
        let panelFrame = controller.window.frame
        expect(controller.window.alphaValue < 0.02, "The first frame is placed before the panel becomes visible")
        pump(0.10)
        let intermediate = surfaceFrame(controller)
        expect(controller.window.alphaValue > 0 && controller.window.alphaValue < 1,
               "Opening renders an intermediate opacity")
        expect(intermediate.minY < openingFrame.minY && intermediate.width > openingFrame.width
               && sharesAnchor(intermediate, openingFrame), "Opening expands downward around the same anchor")
        try snapshot("opening")
        pump()
        let settledFrame = surfaceFrame(controller)
        expect(controller.window.alphaValue == 1 && settledFrame.minY < intermediate.minY,
               "Opening settles at full opacity below its intermediate position")
        expect(settledFrame.width > intermediate.width && sharesAnchor(settledFrame, openingFrame),
               "The menu grows symmetrically and keeps its top edge fixed")
        expect(controller.window.frame == panelFrame, "Scaling the surface preserves the native window frame")
        activate(controller)
        expect(controller.isShown && controller.window.isKeyWindow, "Popover opens and accepts keyboard focus")
        expect(abs(controller.naturalContentSize.width - 380) < 1, "Keep the approved content width")
        if #available(macOS 26.0, *) {
            let glass = descendants(root).compactMap { $0 as? NSGlassEffectView }
            expect(glass.count == 1 && glass[0].style == .regular
                   && glass[0].cornerRadius == 24 && glass[0].contentView != nil,
                   "A single native Liquid Glass surface contains the menu")
        }
        expect(controller.window.frame.minX >= screen.visibleFrame.minX && controller.window.frame.maxX <= screen.visibleFrame.maxX,
               "Popover stays horizontally on screen")
        let collapsed = controller.naturalContentSize.height
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            controller.window.appearance = NSAppearance(named: appearance)
            pump()
            try snapshot(name)
        }
        var stopped = 0, started = 0, web = 0, shown = 0, downloaded = 0, quit = 0
        model.onStop = { stopped += 1 }
        model.onStart = { started += 1 }
        model.onOpenWeb = { web += 1 }
        model.onShowWindow = { shown += 1 }
        model.onDownload = { downloaded += 1 }
        model.onQuit = { quit += 1 }
        click(x: 68, y: 112, in: controller)
        click(x: 190, y: 112, in: controller)
        click(x: 310, y: 112, in: controller)
        click(x: 60, y: 20, in: controller)
        click(x: 345, y: 20, in: controller)
        expect(stopped == 1, "Stop click reaches the existing callback")
        expect(web == 1 && shown == 1, "Web UI and window clicks reach the existing callbacks")
        expect(downloaded == 1 && quit == 1, "Footer clicks reach the existing callbacks")

        let originalContent = controller.contentView.frame
        let originalScale = originalContent.height / controller.naturalContentSize.height
        let qrRowFromTop = (originalContent.maxY - 64) / originalScale
        let qrColumnFromLeft = (110 - originalContent.minX) / originalScale
        func clickQR() {
            let content = controller.contentView.frame
            let scale = content.height / controller.naturalContentSize.height
            click(x: content.minX + qrColumnFromLeft * scale,
                  y: content.maxY - qrRowFromTop * scale, in: controller)
        }
        clickQR()
        pump(0.35)
        expect(model.showsQRCode && controller.naturalContentSize.height > collapsed + 180,
               "QR disclosure expands the content")
        expect(controller.window.frame.minY >= screen.visibleFrame.minY,
               "Expanded content stays above the screen edge")
        expect(controller.contentView.frame.width < controller.naturalContentSize.width,
               "Expanded QR scales to fit the constrained screen height")
        try snapshot("qr-dark")
        clickQR()
        pump(0.35)
        expect(!model.showsQRCode && abs(controller.naturalContentSize.height - collapsed) < 1,
               "Collapsing QR restores the original height")

        model.canStop = false
        model.canStart = true
        model.isRunning = false
        model.activeTitle = nil
        model.materialIsActive = false
        model.speedText = "0 МБ/с"
        model.bufferProgress = nil
        model.speedSamples = []
        model.statusText = "Сервер остановлен"
        model.statusKind = .stopped
        pump()
        click(x: 68, y: 112, in: controller)
        expect(started == 1, "Stopped state routes Start correctly")
        model.canStart = false
        pump()
        click(x: 68, y: 112, in: controller)
        expect(started == 1, "Unavailable actions stay disabled")
        try snapshot("stopped-dark")

        model.preferences.showsRecentMaterial = false
        model.preferences.showsSpeed = false
        model.preferences.showsQuickActions = false
        model.preferences.showsQRCode = false
        pump()
        expect(controller.naturalContentSize.height < 150, "Hidden blocks leave no empty cards or separator gaps")
        model.language = .english
        model.preferences = .defaults
        model.preferences.sectionOrder = [.qrCode, .quickActions, .speed, .recentMaterial]
        pump()
        expect(controller.naturalContentSize.width == 380, "English and reordered blocks retain the fixed width")
        try snapshot("english-dark")

        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        activate(controller)
        let closesBeforeEscape = closed
        controller.window.sendEvent(escape)
        pump()
        expect(!controller.isShown && closed == closesBeforeEscape + 1, "Escape dismisses the menu and removes dismissal monitors")
        controller.performClose(nil)
        expect(closed == closesBeforeEscape + 1, "Repeated dismissal is harmless")
        controller.show(relativeTo: anchor)
        pump()
        activate(controller)
        expect(controller.isShown, "Menu reopens after Escape")
        let closesBeforeResign = closed
        controller.window.resignKey()
        pump()
        expect(!controller.isShown && closed == closesBeforeResign + 1, "Losing focus dismisses the menu")

        controller.show(relativeTo: anchor)
        pump()
        activate(controller)
        let closesBeforeToggle = closed
        controller.shouldKeepOpenOnKeyLoss = { true }
        controller.window.resignKey()
        pump()
        expect(controller.isShown && closed == closesBeforeToggle,
               "The status button can take focus before delivering its toggle")
        controller.performClose(nil)
        expect(!controller.isShown && closed == closesBeforeToggle + 1,
               "The second status click closes the menu exactly once")
        expect(controller.window.isVisible, "Closing leaves the panel onscreen for the transition")
        let closingStart = surfaceFrame(controller)
        pump(0.08)
        let closingFrame = surfaceFrame(controller)
        let closingAlpha = controller.window.alphaValue
        expect(closingAlpha > 0 && closingAlpha < 1, "Closing renders an intermediate opacity")
        expect(closingFrame.minY > closingStart.minY && closingFrame.width < closingStart.width
               && sharesAnchor(closingFrame, closingStart), "Closing folds upward around the same anchor")
        try snapshot("closing")
        controller.show(relativeTo: anchor)
        expect(controller.isShown && surfaceFrame(controller) == closingFrame
               && abs(controller.window.alphaValue - closingAlpha) < 0.08,
               "A quick click reverses the close from the current frame and opacity")
        pump()
        expect(controller.isShown && controller.window.alphaValue == 1,
               "A cancelled close cannot hide the reopened panel")
        controller.performClose(nil)
        pump()
        expect(!controller.window.isVisible, "The window is ordered out after closing")
        controller.shouldKeepOpenOnKeyLoss = nil
        // Each extra works independently of the original quick-actions group.
        var onlyExtras = MenuBarPreferences.defaults
        onlyExtras.showsRecentMaterial = false
        onlyExtras.showsSpeed = false
        onlyExtras.showsQuickActions = false
        onlyExtras.showsQRCode = false
        model.language = .russian
        model.isRunning = true
        model.canStop = true
        model.isRestarting = false
        var restarts = 0, settings = 0, updates = 0, library = 0
        model.onRestart = { restarts += 1 }
        model.onShowSettings = { settings += 1 }
        model.onShowUpdates = { updates += 1 }
        model.onShowLibrary = { library += 1 }
        for option in [MenuBarExtraOption.restart, .settings, .activeTorrents, .updateStatus] {
            var selected = onlyExtras
            selected[keyPath: option.keyPath] = true
            model.preferences = selected
            controller.show(relativeTo: anchor)
            pump()
            expect(controller.naturalContentSize.height < 220, "A single extra does not bring hidden blocks back")
            click(x: 100, y: 60, in: controller)
            controller.performClose(nil)
        }
        expect(restarts == 1 && settings == 1 && updates == 1 && library == 1,
               "Restart, settings, updates, and library actions route independently")
        var copyOnly = onlyExtras
        copyOnly.showsCopyAddress = true
        model.preferences = copyOnly
        controller.show(relativeTo: anchor)
        pump()
        click(x: 354, y: 60, in: controller)
        expect(NSPasteboard.general.string(forType: .string) == model.webUIAddress, "Copy writes the full connection URL")
        controller.performClose(nil)
        var restartOnly = onlyExtras
        restartOnly.showsRestart = true
        model.preferences = restartOnly
        model.isRestarting = true
        controller.show(relativeTo: anchor)
        pump()
        click(x: 100, y: 60, in: controller)
        expect(restarts == 1, "Prevent duplicate restarts while busy")
        controller.performClose(nil)

        var all = MenuBarPreferences.defaults
        for option in MenuBarExtraOption.allCases { all[keyPath: option.keyPath] = true }
        model.preferences = all
        model.isRestarting = false
        model.statusText = "Сервер запущен"
        model.statusKind = .running
        model.activeTitle = "Дюна: Часть вторая (2024)"
        model.materialIsActive = true
        model.bufferProgress = 0.68
        model.speedText = "12,4 МБ/с"
        model.speedSamples = [2, 2.4, 2.1, 4, 3.7, 5, 4.7, 6, 5.2, 7, 8, 7.4, 9, 8.3, 10, 9.1, 11, 10.4, 9.8, 12, 11.4, 12.4]
        model.installedVersion = "MatriX.147"
        model.availableVersion = "MatriX.147.1"
        model.activeTorrentCount = 3
        model.cacheSnapshot = MenuBarCacheSnapshot(used: 640 * 1024 * 1024, capacity: 2 * 1024 * 1024 * 1024)

        func exportView<V: View>(_ view: V, name: String, appearance: NSAppearance.Name) throws -> NSHostingView<V> {
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: appearance)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let preview = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            preview.isReleasedWhenClosed = false
            preview.contentView = host
            preview.appearance = host.appearance
            preview.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            host.layoutSubtreeIfNeeded()
            pump()
            if let directory = ProcessInfo.processInfo.environment["MENU_BAR_SNAPSHOT_DIR"] {
                let target = URL(fileURLWithPath: directory, isDirectory: true)
                let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: target.appendingPathComponent("menu-bar-\(name).png"))
            }
            preview.orderOut(nil)
            return host
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let full = try exportView(MenuBarPopoverView(model: model), name: "all-enabled-\(name)", appearance: appearance)
            expect(full.bounds.height > collapsed + 200, "Export every enabled block, including below the viewport")
        }
        let originalParentFrame = parent.frame
        parent.setFrameOrigin(NSPoint(x: parent.frame.minX, y: screen.visibleFrame.minY + 280))
        NSApp.activate(ignoringOtherApps: true)
        controller.show(relativeTo: anchor)
        pump()
        activate(controller)
        expect(controller.window.isKeyWindow, "The fitted menu is active before testing native mouse clicks")
        expect(controller.window.frame.minY >= screen.visibleFrame.minY, "All extras fit the screen without scrolling")
        expect(controller.contentView.convert(controller.contentView.bounds, to: root).height < controller.naturalContentSize.height,
               "Limited space fits an oversized menu instead of clipping its bottom")
        expect(!descendants(root).contains { $0 is NSScrollView }, "The menu has no scrolling container")
        let visibleContent = controller.contentView.convert(controller.contentView.bounds, to: root)
        expect(root.bounds.insetBy(dx: 0.5, dy: 0.5).contains(visibleContent),
               "The whole menu, including its footer, fits inside the visible panel")
        let originalBounds = controller.contentView.bounds
        let originalFrame = controller.window.frame
        for delta: Int32 in [-240, 240] {
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: delta, wheel2: 0, wheel3: 0)!
            controller.contentView.scrollWheel(with: NSEvent(cgEvent: wheel)!)
            pump(0.1)
        }
        expect(controller.contentView.bounds == originalBounds && controller.window.frame == originalFrame,
               "Precise upward and downward scroll events must not move the menu")
        let quitsBeforeFitClick = quit
        let fittedScale = controller.contentView.bounds.width / controller.naturalContentSize.width
        let footerY = controller.contentView.isFlipped ? controller.contentView.bounds.maxY - 20 * fittedScale : 20 * fittedScale
        let quitPoint = controller.contentView.convert(NSPoint(x: 355 * fittedScale, y: footerY), to: root)
        try snapshot("fitted-menu")
        click(x: quitPoint.x, y: quitPoint.y, in: controller)
        expect(quit == quitsBeforeFitClick + 1, "The fitted menu footer keeps correct native hit testing")
        controller.performClose(nil)
        parent.setFrame(originalParentFrame, display: false)

        // The existing native editor must wrap ten draggable chips and move
        // items between rows without changing their independent visibility.
        var editedOrder = all.sectionOrder
        let editor = try exportView(MenuBarEditorPreview(preferences: all, language: .russian) {
            editedOrder = $0
        }, name: "editor-all-enabled", appearance: .aqua)
        guard let orderControl = descendants(editor).first(where: {
            String(describing: type(of: $0)) == "MenuBarSectionOrderNSView"
        }) else { fatalError("Native order editor missing") }
        let chips = orderControl.subviews
        expect(chips.count == 10, "All old and new sections can be reordered")
        expect(chips.allSatisfy { $0.frame.maxX <= orderControl.bounds.maxX + 1 && $0.frame.minX >= 0 },
               "Order chips wrap without horizontal clipping")
        expect(Set(chips.map { Int($0.frame.minY) }).count > 1, "Editor uses several rows")
        let first = chips.first { $0.accessibilityLabel() == MenuBarPopoverSection.serverVersion.title(language: .russian) }!
        let last = chips.first { $0.accessibilityLabel() == MenuBarPopoverSection.settings.title(language: .russian) }!
        func dragEvent(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: orderControl.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: orderControl.window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let source = NSPoint(x: last.frame.midX, y: last.frame.midY)
        let destination = NSPoint(x: first.frame.midX, y: first.frame.midY)
        orderControl.mouseDown(with: dragEvent(.leftMouseDown, at: source))
        orderControl.mouseDragged(with: dragEvent(.leftMouseDragged, at: destination))
        orderControl.mouseUp(with: dragEvent(.leftMouseUp, at: destination))
        pump()
        expect(editedOrder.first == .settings && editedOrder.count == 10, "Drag a new block across editor rows")

        let fallback = MenuBarPopoverController(model: model, usesGlass: false, reduceMotion: { true })
        fallback.show(relativeTo: anchor)
        let fallbackFrame = surfaceFrame(fallback)
        pump(0.07)
        let fallbackSurfaces = descendants(fallback.window.contentView!).compactMap { $0 as? NSVisualEffectView }
        expect(fallbackSurfaces.count == 1 && fallbackSurfaces[0].material == .popover
               && fallbackSurfaces[0].maskImage != nil, "The older macOS fallback keeps its native blur and shape")
        expect(surfaceFrame(fallback) == fallbackFrame && (0..<1).contains(fallback.window.alphaValue),
               "Reduce Motion fades the menu without moving it")
        fallback.performClose(nil, animated: false)

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        guard let statusButton = statusItem.button else { fatalError("System status button missing") }
        statusButton.image = NSImage(systemSymbolName: "bolt.circle", accessibilityDescription: "Motion test")
        let statusController = MenuBarPopoverController(
            model: MenuBarPopoverModel(), nonactivating: true, reduceMotion: { false }
        )
        statusController.shouldKeepOpenOnKeyLoss = { true }
        defer { statusController.performClose(nil, animated: false) }
        let target = StatusMotionTarget { button in
            if statusController.isShown {
                statusController.performClose(button)
            } else {
                statusController.show(relativeTo: button)
            }
        }
        statusButton.target = target
        statusButton.action = #selector(StatusMotionTarget.toggle(_:))
        pump(0.1)
        expect(statusButton.window != nil, "The motion check uses an actual system menu-bar item")
        let movingView = statusController.window.contentView!.subviews[0]
        movingView.postsFrameChangedNotifications = true
        var frames: [(frame: NSRect, opacity: CGFloat)] = []
        let frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: movingView, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                frames.append((surfaceFrame(statusController), statusController.window.alphaValue))
            }
        }
        defer { NotificationCenter.default.removeObserver(frameObserver) }
        statusButton.performClick(nil)
        pump()
        let statusRest = surfaceFrame(statusController)
        let openingFrames = frames.filter { $0.opacity > 0.05 && $0.opacity < 0.95 }
        expect(statusController.isShown && openingFrames.count > 1
               && openingFrames.first!.frame.width < openingFrames.last!.frame.width
               && openingFrames.allSatisfy {
                   sharesAnchor($0.frame, statusRest) && $0.frame.minY > statusRest.minY
               }, "Opening from the system menu bar expands down without horizontal drift")
        frames.removeAll()
        statusButton.performClick(nil)
        pump()
        let closingFrames = frames.filter { $0.opacity > 0.05 && $0.opacity < 0.95 }
        expect(!closingFrames.isEmpty && closingFrames.allSatisfy {
            sharesAnchor($0.frame, statusRest) && $0.frame.minY > statusRest.minY
                && $0.frame.width < statusRest.width
        }, "Closing from the system menu bar folds up without horizontal drift")
        expect(!statusController.window.isVisible, "The system menu-bar panel closes at the end of the animation")
        withExtendedLifetime(target) {}
        print("Native menu bar UI: \(checks) checks passed")
    }
}

@MainActor
private final class StatusMotionTarget: NSObject {
    let action: (NSStatusBarButton) -> Void

    init(action: @escaping (NSStatusBarButton) -> Void) {
        self.action = action
    }

    @objc func toggle(_ sender: NSStatusBarButton) { action(sender) }
}

private struct MenuBarEditorPreview: View {
    let preferences: MenuBarPreferences
    let language: AppLanguage
    let onChange: ([MenuBarPopoverSection]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Редактор меню").font(.system(size: 22, weight: .semibold))
            Text("Дополнительные элементы").font(.headline)
            VStack(spacing: 10) {
                ForEach(MenuBarExtraOption.allCases) { option in
                    HStack {
                        Text(option.title(language: language))
                        Spacer()
                        Toggle("", isOn: .constant(preferences[keyPath: option.keyPath]))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                    if option != MenuBarExtraOption.allCases.last { Divider() }
                }
            }
            Text("Порядок элементов").font(.headline)
            Text("Перетащите любой блок на нужное место. Отключённые элементы показаны бледнее.")
                .font(.caption).foregroundStyle(.secondary)
            MenuBarSectionOrderView(sections: preferences.sectionOrder, preferences: preferences,
                                    language: language, onChange: onChange)
        }
        .padding(24)
        .frame(width: 650)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
