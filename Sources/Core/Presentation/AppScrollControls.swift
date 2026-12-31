import AppKit
import Observation
import SwiftUI

struct AppScrollContentMask: View {
    let topInset: CGFloat
    let bottomInset: CGFloat
    let fadeLength: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: max(0, topInset - fadeLength))

            LinearGradient(
                colors: [.clear, .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: min(fadeLength, topInset))

            Color.black
                .frame(maxHeight: .infinity)

            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(0.56), location: 0.24),
                    .init(color: .black.opacity(0.12), location: 0.52),
                    .init(color: .black.opacity(0.035), location: 0.86),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: bottomInset)
        }
        .accessibilityHidden(true)
    }
}

struct AppScrollMetrics: Equatable {
    static let zero = AppScrollMetrics()

    var offset: CGFloat = 0
    var contentLength: CGFloat = 0
    var containerLength: CGFloat = 0

    init() {}

    init(_ geometry: ScrollGeometry, axis: Axis = .vertical) {
        switch axis {
        case .vertical:
            offset = geometry.contentOffset.y
            contentLength = geometry.contentSize.height
            containerLength = geometry.containerSize.height
        case .horizontal:
            offset = geometry.contentOffset.x
            contentLength = geometry.contentSize.width
            containerLength = geometry.containerSize.width
        }
    }
}

// Scroll geometry changes every frame. Only the mask and indicator observe these values.
@Observable final class AppScrollIndicatorState {
    var metrics = AppScrollMetrics.zero
    var isVisible = false
    var fade = AppScrollFadeStrengths.clear

    func setScrolling(_ isScrolling: Bool, reduceMotion: Bool) {
        guard isVisible != isScrolling else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: isScrolling ? 0.08 : 0.24)) {
            isVisible = isScrolling
        }
    }
}

struct AppScrollFadeStrengths: Equatable {
    static let clear = Self(top: 0, bottom: 0)
    let top: Double
    let bottom: Double
}

/// A vertical list with independent, scroll-driven edge fading and indicator updates.
/// The mask and indicator observe geometry in their own views so scrolling does
/// not invalidate the list content or its rows.
struct AppFadingScrollView<Content: View>: View {
    private struct ScrollUpdate: Equatable {
        let fade: AppScrollFadeStrengths
        let indicatorMetrics: AppScrollMetrics?
    }

    var fadeLength: CGFloat = 17
    var usesNativeIndicator = false
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scroll = AppScrollIndicatorState()

    var body: some View {
        ScrollView {
            content()
                .background {
                    if !usesNativeIndicator { AppNativeScrollIndicatorHider() }
                }
        }
        .scrollIndicators(usesNativeIndicator ? .automatic : .hidden)
        .onScrollGeometryChange(for: ScrollUpdate.self) { geometry in
            let metrics = AppScrollMetrics(geometry)
            return ScrollUpdate(
                fade: AppVerticalScrollEdgeMask.strengths(metrics: metrics, fadeLength: fadeLength),
                indicatorMetrics: usesNativeIndicator ? nil : metrics
            )
        } action: { _, update in
            if scroll.fade != update.fade { scroll.fade = update.fade }
            if let metrics = update.indicatorMetrics, scroll.metrics != metrics {
                scroll.metrics = metrics
            }
        }
        .onScrollPhaseChange { _, phase in
            guard !usesNativeIndicator else { return }
            scroll.setScrolling(phase.isScrolling, reduceMotion: reduceMotion)
        }
        .mask {
            AppVerticalScrollEdgeMask(fadeLength: fadeLength) { scroll.fade }
        }
        .overlay {
            if !usesNativeIndicator {
                AppScrollIndicatorOverlay(state: scroll, topInset: 0, bottomInset: 0)
            }
        }
    }
}

struct AppVerticalScrollEdgeMask: View {
    let fadeLength: CGFloat
    let strengths: () -> AppScrollFadeStrengths

    static func strengths(metrics: AppScrollMetrics, fadeLength: CGFloat) -> AppScrollFadeStrengths {
        let travel = max(0, metrics.contentLength - metrics.containerLength)
        guard metrics.containerLength > 0, travel > 0, fadeLength > 0 else { return .clear }
        let distance = fadeLength
        let offset = min(travel, max(0, metrics.offset))
        return AppScrollFadeStrengths(
            top: Double(min(1, offset / distance)),
            bottom: Double(min(1, (travel - offset) / distance))
        )
    }

    var body: some View {
        let fade = strengths()
        GeometryReader { proxy in
            let edge = min(0.5, max(0, fadeLength) / max(1, proxy.size.height))
            // Match the catalog’s eased transparency curve at both ends.
            LinearGradient(stops: [
                .init(color: .black.opacity(1 - fade.top), location: 0),
                .init(color: .black.opacity(1 - fade.top * 0.92), location: edge * 0.18),
                .init(color: .black.opacity(1 - fade.top * 0.52), location: edge * 0.48),
                .init(color: .black.opacity(1 - fade.top * 0.12), location: edge * 0.77),
                .init(color: .black, location: edge),
                .init(color: .black, location: 1 - edge),
                .init(color: .black.opacity(1 - fade.bottom * 0.12), location: 1 - edge * 0.77),
                .init(color: .black.opacity(1 - fade.bottom * 0.52), location: 1 - edge * 0.48),
                .init(color: .black.opacity(1 - fade.bottom * 0.92), location: 1 - edge * 0.18),
                .init(color: .black.opacity(1 - fade.bottom), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }
}

struct AppScrollIndicatorOverlay: View {
    let state: AppScrollIndicatorState
    let topInset: CGFloat
    let bottomInset: CGFloat

    var body: some View {
        AppScrollIndicator(
            metrics: state.metrics,
            topInset: topInset,
            bottomInset: bottomInset,
            isVisible: state.isVisible
        )
    }
}

struct AppScrollIndicator: View {
    let metrics: AppScrollMetrics
    let topInset: CGFloat
    let bottomInset: CGFloat
    let isVisible: Bool
    var axis: Axis = .vertical

    var body: some View {
        GeometryReader { proxy in
            let vertical = axis == .vertical
            let length = vertical ? proxy.size.height : proxy.size.width
            let trackLength = max(0, length - topInset - bottomInset)
            let viewportRatio = min(1, metrics.containerLength / max(metrics.contentLength, 1))
            let thumbLength = min(trackLength, max(28, trackLength * viewportRatio))
            let maximumOffset = max(1, metrics.contentLength - metrics.containerLength)
            let progress = min(1, max(0, metrics.offset / maximumOffset))
            let center = topInset + thumbLength / 2 + (trackLength - thumbLength) * progress

            Capsule()
                .fill(Color.secondary.opacity(0.72))
                .frame(width: vertical ? 3 : thumbLength, height: vertical ? thumbLength : 3)
                .position(
                    x: vertical ? proxy.size.width - 4 : center,
                    y: vertical ? center : proxy.size.height - 4
                )
                .opacity(isVisible && metrics.contentLength > metrics.containerLength ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct AppNativeScrollIndicatorHider: NSViewRepresentable {
    var axis: Axis = .vertical

    private static func hideScroller(_ axis: Axis, in scrollView: NSScrollView) {
        // With the macOS legacy scroller style, AppKit reserves a full-width
        // gutter before SwiftUI hides the native indicator. Switching
        // to overlay first guarantees that no content width is consumed. Keep
        // this operation idempotent because SwiftUI may restore the native
        // scroller after replacing or relaying out its internal NSScrollView.
        var needsRetile = false

        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
            needsRetile = true
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
            needsRetile = true
        }
        let hasScroller = axis == .vertical ? \.hasVerticalScroller : \NSScrollView.hasHorizontalScroller
        let scroller = axis == .vertical ? \.verticalScroller : \NSScrollView.horizontalScroller
        if scrollView[keyPath: hasScroller] {
            scrollView[keyPath: hasScroller] = false
            needsRetile = true
        }
        if let nativeScroller = scrollView[keyPath: scroller] {
            nativeScroller.removeFromSuperview()
            scrollView[keyPath: scroller] = nil
            needsRetile = true
        }

        guard needsRetile else { return }
        scrollView.tile()
        scrollView.needsLayout = true
    }

    func makeNSView(context: Context) -> LocatorView {
        let view = LocatorView()
        view.axis = axis
        view.scheduleUpdates()
        return view
    }

    func updateNSView(_ nsView: LocatorView, context: Context) {
        nsView.axis = axis
        nsView.scheduleUpdates()
    }

    final class LocatorView: NSView {
        var axis: Axis = .vertical
        private var windowUpdateObserver: NSObjectProtocol?
        private var updateIsScheduled = false

        deinit {
            if let windowUpdateObserver {
                NotificationCenter.default.removeObserver(windowUpdateObserver)
            }
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            scheduleUpdates()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            if let windowUpdateObserver {
                NotificationCenter.default.removeObserver(windowUpdateObserver)
                self.windowUpdateObserver = nil
            }

            if let window {
                windowUpdateObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didUpdateNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.maintainEnclosingScrollView()
                }
            }

            scheduleUpdates()
        }

        override func layout() {
            super.layout()
            scheduleImmediateUpdate()
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        func scheduleUpdates() {
            maintainEnclosingScrollView()
            for delay in [0.03, 0.12, 0.35] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.maintainEnclosingScrollView()
                }
            }
        }

        private func scheduleImmediateUpdate() {
            guard !updateIsScheduled else { return }
            updateIsScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.updateIsScheduled = false
                self.maintainEnclosingScrollView()
            }
        }

        private func maintainEnclosingScrollView() {
            // The locator is mounted in the ScrollView's content, so AppKit can
            // resolve its exact owner through the view hierarchy. Do not scan
            // the window by coordinates: animated SwiftUI transitions may keep
            // the outgoing and incoming scroll views alive at the same frame.
            guard let enclosingScrollView else { return }
            AppNativeScrollIndicatorHider.hideScroller(axis, in: enclosingScrollView)
        }
    }
}
