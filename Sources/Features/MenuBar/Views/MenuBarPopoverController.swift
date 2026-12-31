import AppKit
import Combine
import QuartzCore
import SwiftUI

/// Positions the popover and animates its material and content together.
@MainActor
final class MenuBarPopoverController: NSObject, NSWindowDelegate {
    private let panel: MenuBarPanel
    private let motionView = MenuBarMotionView()
    private let materialView: NSView
    private let legacySurface: MenuBarPopoverShell?
    private let model: MenuBarPopoverModel
    private let measurementView: NSHostingView<MenuBarPopoverView>
    private let hostingView: NSHostingView<MenuBarPopoverPresentation>
    private let reduceMotion: () -> Bool
    private weak var anchor: NSView?
    private var modelChanges: AnyCancellable?
    private var displayLink: CADisplayLink?
    private var restingFrame = NSRect.zero
    private var openness = 1.0
    private var animatesSize = true
    private var isClosing = false
    var onClose: (() -> Void)?
    var shouldKeepOpenOnKeyLoss: (() -> Bool)?

    var isShown: Bool { panel.isVisible && !isClosing }
    var isNonactivating: Bool { panel.styleMask.contains(.nonactivatingPanel) }
    var window: NSWindow { panel }
    var contentView: NSView { hostingView }
    var naturalContentSize: NSSize { measurementView.fittingSize }

    init(
        model: MenuBarPopoverModel,
        nonactivating: Bool = false,
        usesGlass: Bool = true,
        reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    ) {
        self.model = model
        self.reduceMotion = reduceMotion
        panel = MenuBarPanel(nonactivating: nonactivating)
        measurementView = NSHostingView(rootView: MenuBarPopoverView(model: model))
        hostingView = NSHostingView(rootView: MenuBarPopoverPresentation(
            model: model, size: .zero, scale: 1, colorScheme: .light
        ))
        if #available(macOS 26.0, *), usesGlass {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 24
            glass.contentView = NSView()
            materialView = glass
            legacySurface = nil
        } else {
            let shell = MenuBarPopoverShell()
            shell.autoresizesSubviews = false
            shell.addSubview(hostingView)
            materialView = shell
            legacySurface = shell
        }
        super.init()
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.onEscape = { [weak self] in self?.performClose(nil) }
        let container = NSView()
        container.wantsLayer = true
        motionView.wantsLayer = true
        motionView.autoresizesSubviews = false
        motionView.addSubview(materialView)
        if legacySurface == nil { motionView.addSubview(hostingView) }
        motionView.onAppearanceChange = { [weak self] in
            guard let self, self.isShown else { return }
            self.synchronizeLayout()
        }
        container.addSubview(motionView)
        panel.contentView = container
        modelChanges = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isShown else { return }
                self.synchronizeLayout()
            }
        }
    }

    func show(relativeTo view: NSView) {
        let isReopening = isClosing
        let wasVisible = panel.isVisible
        isClosing = false
        panel.ignoresMouseEvents = false
        if !isReopening { animatesSize = !reduceMotion() }
        if !wasVisible { openness = 0 }
        anchor = view
        synchronizeLayout()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(hostingView)
        // AppKit can resynchronize the window on ordering it in. Keep its first
        // visible position and opacity explicit before the first display tick.
        applyPresentation()
        if !wasVisible || isReopening { transition(opening: true) }
    }

    func performClose(_ sender: Any?, animated: Bool = true) {
        if isClosing {
            if !animated { finishClosing(sender) }
            return
        }
        guard isShown || (isNonactivating && anchor != nil) else { return }
        isClosing = true
        panel.ignoresMouseEvents = true
        onClose?()
        if animated && panel.isVisible {
            transition(opening: false)
        } else {
            finishClosing(sender)
        }
    }

    private func finishClosing(_ sender: Any?) {
        stopTransition()
        if isNonactivating { anchor = nil }
        panel.orderOut(sender)
        openness = 1
        isClosing = false
        applyPresentation()
    }

    private func transition(opening: Bool) {
        stopTransition()
        let target = opening ? 1.0 : 0.0
        let distance = abs(target - openness)
        guard distance > 0, let screen = panel.screen ?? anchor?.window?.screen ?? NSScreen.main else {
            endTransition(at: target)
            return
        }
        let duration = animatesSize ? (opening ? 0.35 : 0.19) : 0.17
        let driver = FrameTransition(
            from: openness, to: target, duration: duration * max(0.35, distance)
        ) { [weak self] value, finished in
            guard let self else { return }
            if finished {
                self.endTransition(at: target)
            } else {
                self.openness = value
                self.applyPresentation()
            }
        }
        let link = screen.displayLink(
            target: driver, selector: #selector(FrameTransition.step(_:))
        )
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    private func stopTransition() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func endTransition(at target: Double) {
        if target == 0 {
            finishClosing(nil)
        } else {
            stopTransition()
            openness = 1
            applyPresentation()
        }
    }

    private func applyPresentation() {
        guard !restingFrame.isEmpty else { return }
        let scale = animatesSize ? 0.48 + 0.52 * openness : 1
        let size = NSSize(width: restingFrame.width * scale, height: restingFrame.height * scale)
        // Keep the settled horizontal center, including when the status item
        // is near a screen edge and the full-size window has been clamped.
        let surfaceFrame = NSRect(
            x: (restingFrame.width - size.width) / 2, y: restingFrame.height - size.height,
            width: size.width, height: size.height
        )
        panel.alphaValue = animatesSize ? openness * openness : openness
        panel.ignoresMouseEvents = isClosing || (animatesSize && openness < 0.85)

        let layoutBounds = NSRect(origin: .zero, size: restingFrame.size)
        if motionView.frame != surfaceFrame { motionView.frame = surfaceFrame }
        if motionView.bounds != layoutBounds { motionView.bounds = layoutBounds }
    }

    func synchronizeLayout() {
        guard let anchor, let anchorWindow = anchor.window,
              let screen = anchorWindow.screen ?? NSScreen.main else { return }

        measurementView.layoutSubtreeIfNeeded()
        let ideal = naturalContentSize
        guard ideal.width > 0, ideal.height > 0 else { return }
        let anchorRect = anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let available = screen.visibleFrame.insetBy(dx: 4, dy: 4)
        let arrowHeight = legacySurface == nil ? 0 : MenuBarPopoverShell.arrowHeight
        let top = min(anchorRect.minY - (legacySurface == nil ? 5 : 0), available.maxY)
        // Keep all entries reachable without a scrolling or bouncing container.
        // Normal menus stay at their natural size; oversized menus fit the screen.
        let availableContentHeight = max(top - available.minY - arrowHeight - 2, 1)
        let scale = min(1, availableContentHeight / ideal.height)
        let contentSize = NSSize(width: ideal.width * scale, height: ideal.height * scale)
        let width = contentSize.width + 2
        let height = contentSize.height + 2 + arrowHeight
        let left = min(max(anchorRect.midX - width / 2, available.minX), available.maxX - width)
        restingFrame = NSRect(x: left, y: top - height, width: width, height: height)
        if panel.frame != restingFrame { panel.setFrame(restingFrame, display: false) }
        applyPresentation()
        let bounds = NSRect(origin: .zero, size: restingFrame.size)
        if materialView.frame != bounds { materialView.frame = bounds }
        legacySurface?.arrowX = min(max(anchorRect.midX - left, 20), width - 20)
        legacySurface?.updateSurfaceMask()
        let isDark = motionView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        hostingView.rootView = MenuBarPopoverPresentation(
            model: model, size: ideal, scale: scale, colorScheme: isDark ? .dark : .light
        )
        hostingView.frame = NSRect(origin: NSPoint(x: 1, y: 1), size: contentSize)
        materialView.needsDisplay = true
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard shouldKeepOpenOnKeyLoss?() != true else { return }
        performClose(nil)
    }

    deinit {
        displayLink?.invalidate()
    }

    @MainActor
    private final class FrameTransition: NSObject {
        let from: Double
        let to: Double
        let duration: TimeInterval
        let update: (Double, Bool) -> Void
        private var start: CFTimeInterval?

        init(from: Double, to: Double, duration: TimeInterval, update: @escaping (Double, Bool) -> Void) {
            self.from = from
            self.to = to
            self.duration = duration
            self.update = update
        }

        @objc func step(_ link: CADisplayLink) {
            let firstFrame = start ?? link.targetTimestamp
            start = firstFrame
            let progress = min(1, max(0, (link.targetTimestamp - firstFrame) / duration))
            let eased = to > from
                ? 1 - pow(1 - progress, 3)
                : progress * progress * (3 - 2 * progress)
            update(from + (to - from) * eased, progress == 1)
        }
    }
}

private struct MenuBarPopoverPresentation: View {
    let model: MenuBarPopoverModel
    let size: NSSize
    let scale: CGFloat
    let colorScheme: ColorScheme

    var body: some View {
        MenuBarPopoverView(model: model)
            .environment(\.colorScheme, colorScheme)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
    }
}

private final class MenuBarMotionView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

private final class MenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(nonactivating: Bool) {
        let styleMask: NSWindow.StyleMask = nonactivating ? [.borderless, .nonactivatingPanel] : [.borderless]
        super.init(contentRect: .zero, styleMask: styleMask, backing: .buffered, defer: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private final class MenuBarPopoverShell: NSVisualEffectView {
    static let arrowHeight: CGFloat = 8
    var arrowX: CGFloat = 190
    private var maskedSize = NSSize.zero
    private var maskedArrowX: CGFloat = .nan

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureSurface()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureSurface()
    }

    private func configureSurface() {
        material = .popover
        blendingMode = .behindWindow
        state = .active
    }

    func updateSurfaceMask() {
        guard bounds.width > 0, bounds.height > 0,
              bounds.size != maskedSize || arrowX != maskedArrowX else { return }
        maskedSize = bounds.size
        maskedArrowX = arrowX
        let path = surfacePath
        maskImage = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.white.setFill()
            path.fill()
            return true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.separatorColor.setStroke()
        let path = surfacePath
        path.lineWidth = 1
        path.stroke()
    }

    private var surfacePath: NSBezierPath {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let top = rect.maxY - Self.arrowHeight
        let radius: CGFloat = 12
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + radius, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX - radius, y: rect.minY))
        path.appendArc(withCenter: NSPoint(x: rect.maxX - radius, y: rect.minY + radius),
                       radius: radius, startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: rect.maxX, y: top - radius))
        path.appendArc(withCenter: NSPoint(x: rect.maxX - radius, y: top - radius),
                       radius: radius, startAngle: 0, endAngle: 90)
        path.line(to: NSPoint(x: arrowX + 8, y: top))
        path.line(to: NSPoint(x: arrowX, y: rect.maxY))
        path.line(to: NSPoint(x: arrowX - 8, y: top))
        path.line(to: NSPoint(x: rect.minX + radius, y: top))
        path.appendArc(withCenter: NSPoint(x: rect.minX + radius, y: top - radius),
                       radius: radius, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + radius))
        path.appendArc(withCenter: NSPoint(x: rect.minX + radius, y: rect.minY + radius),
                       radius: radius, startAngle: 180, endAngle: 270)
        path.close()
        return path
    }
}
