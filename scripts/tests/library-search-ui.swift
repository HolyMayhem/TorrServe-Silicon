import AppKit
import SwiftUI

@MainActor
private final class SearchState: ObservableObject {
    @Published var text = ""
    @Published var focused = false
}

private struct SearchFixture: View {
    @ObservedObject var state: SearchState
    let width: CGFloat

    var body: some View {
        LibrarySearchField(placeholder: "Search", text: $state.text, isFocused: $state.focused)
            .padding(.horizontal, LibrarySearchField.horizontalPadding)
            .frame(width: width, height: LibrarySearchField.height)
            .padding(20)
    }
}

@MainActor
private final class ScrollFixtureState: ObservableObject {
    @Published var target: Int? = nil
}

private struct ScrollFixture: View {
    @ObservedObject var state: ScrollFixtureState
    let count: Int
    let usesNativeIndicator: Bool
    var scrollAnimation: Animation? = nil

    var body: some View {
        ScrollViewReader { proxy in
            AppFadingScrollView(usesNativeIndicator: usesNativeIndicator) {
                LazyVStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { index in
                        Rectangle().fill(Color(red: 1, green: 0, blue: 0)).frame(height: 32).id(index)
                    }
                }
            }
            .onChange(of: state.target) { _, target in
                guard let target else { return }
                withAnimation(scrollAnimation) {
                    proxy.scrollTo(target, anchor: target == count - 1 ? .bottom : .top)
                }
            }
        }
        .frame(width: 200, height: 160)
        .background(.white)
    }
}

@main
struct LibrarySearchUIChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.finishLaunching()
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard condition() else { fatalError(message) }
        }
        func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        func findSearch(in view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField { return field }
            return view.subviews.lazy.compactMap { findSearch(in: $0) }.first
        }

        for width: CGFloat in [175, 260, 286] {
            let state = SearchState()
            let host = NSHostingView(rootView: SearchFixture(state: state, width: width))
            let window = NSWindow(
                contentRect: NSRect(x: 30, y: 30, width: width + 40, height: 80),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            pump()
            host.layoutSubtreeIfNeeded()
            guard let field = findSearch(in: host) else { fatalError("Native search field missing") }
            expect(field.isEditable && field.isSelectable, "Search must remain editable")

            state.focused = true
            pump()
            guard let editor = field.currentEditor() as? NSTextView else { fatalError("Search focus failed") }
            let editingRect = editor.convert(editor.bounds, to: field)
            expect(abs(editingRect.minX - field.searchTextBounds.minX) <= 1,
                   "Focused text and cursor must align with the placeholder, after the search icon")
            expect(editingRect.minX > field.searchButtonBounds.midX + 6,
                   "The editor must not overlap the magnifying glass")
            expect(abs(field.focusRingMaskBounds.height - 28) < 0.5,
                   "Native focus ring must cover the full search capsule height")
            expect(abs(field.focusRingMaskBounds.width - width) < 0.5,
                   "Native focus ring must cover the full search capsule width")

            for character in "Archer" {
                editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                pump()
            }
            expect(state.text == "Archer" && field.stringValue == "Archer",
                   "Typing must update the binding without losing the first character")
            state.text = "The Thing"
            pump()
            expect(field.stringValue == "The Thing", "External query updates must reach the editor")
            guard let cancel = (field.cell as? NSSearchFieldCell)?.cancelButtonCell else {
                fatalError("Native clear button missing")
            }
            cancel.performClick(field)
            pump()
            expect(state.text.isEmpty && field.stringValue.isEmpty, "Clear must also clear the bound query")
            state.focused = false
            pump()
            expect(field.currentEditor() == nil, "Search must release focus when selecting a library item")

            let point = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0)!
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
            NSApp.postEvent(up, atStart: false)
            field.mouseDown(with: down)
            pump()
            guard let clickedEditor = field.currentEditor() as? NSTextView else {
                fatalError("Clicking must focus the search field")
            }
            expect(abs(clickedEditor.convert(clickedEditor.bounds, to: field).minX - field.searchTextBounds.minX) <= 1,
                   "Mouse focus must use the same text inset as keyboard focus")
        }
        func scrollPixels(
            _ count: Int, targets: [Int?], usesNativeIndicator: Bool = false
        ) -> [(top: CGFloat, middle: CGFloat, bottom: CGFloat)] {
            let state = ScrollFixtureState()
            let host = NSHostingView(rootView: ScrollFixture(
                state: state, count: count, usesNativeIndicator: usesNativeIndicator
            ))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 160),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            return targets.map { target in
                state.target = target
                pump()
                host.layoutSubtreeIfNeeded()
                pump()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    fatalError("Scroll mask bitmap unavailable")
                }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let x = bitmap.pixelsWide / 2
                func green(_ y: Int) -> CGFloat {
                    bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!.greenComponent
                }
                return (green(2), green(bitmap.pixelsHigh / 2), green(bitmap.pixelsHigh - 3))
            }
        }

        let samples = scrollPixels(24, targets: [nil, 8, 23])
        let start = samples[0], middle = samples[1], end = samples[2]
        expect(abs(start.top - start.middle) < 0.05 && start.bottom > start.middle + 0.3, "At the start only the bottom should fade: \(start)")
        expect(middle.top > middle.middle + 0.3 && middle.bottom > middle.middle + 0.3 && abs(middle.middle - start.middle) < 0.05,
               "Both edges should fade in the middle without dimming the rows: \(middle)")
        expect(end.top > end.middle + 0.3 && abs(end.bottom - end.middle) < 0.05, "At the end the last row should be fully visible: \(end)")
        let short = scrollPixels(5, targets: [nil])[0]
        expect(abs(short.top - short.middle) < 0.05 && abs(short.bottom - short.middle) < 0.05, "A list that fits should not fade: \(short)")

        let native = scrollPixels(1000, targets: [nil, 500, 999], usesNativeIndicator: true)
        expect(abs(native[0].top - native[0].middle) < 0.05 && native[0].bottom > native[0].middle + 0.3,
               "The long list should fade at its bottom with the native scroller")
        expect(native[1].top > native[1].middle + 0.3 && native[1].bottom > native[1].middle + 0.3,
               "Both edges should fade in the middle of the long list")
        expect(native[2].top > native[2].middle + 0.3 && abs(native[2].bottom - native[2].middle) < 0.05,
               "The final row of the long list should be fully visible")

        do {
            let state = ScrollFixtureState()
            let host = NSHostingView(rootView: ScrollFixture(
                state: state, count: 24, usesNativeIndicator: false, scrollAnimation: .linear(duration: 0.75)
            ))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 160),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            defer { window.close() }

            func indicatorWidth() -> CGFloat {
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    fatalError("Scroll indicator bitmap unavailable")
                }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                let edgeInset = Int(18 * scale)
                let trailingBand = (bitmap.pixelsWide - edgeInset)..<bitmap.pixelsWide
                let widestRow = (edgeInset..<(bitmap.pixelsHigh - edgeInset)).map { y in
                    let rowGreen = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y)!
                        .usingColorSpace(.deviceRGB)!.greenComponent
                    return trailingBand.count { x in
                        let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                        return abs(color.greenComponent - rowGreen) > 0.12
                    }
                }.max() ?? 0
                return CGFloat(widestRow) / scale
            }

            pump()
            host.layoutSubtreeIfNeeded()
            pump()
            let idleWidth = indicatorWidth()
            expect(idleWidth == 0, "The indicator should start hidden: \(idleWidth)")
            state.target = 9
            pump()
            pump()
            let visibleWidth = indicatorWidth()
            expect(abs(visibleWidth - 3) <= 0.5, "Scrolling should show a 3-point indicator: \(visibleWidth)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.75))
            expect(indicatorWidth() == 0, "The indicator should fade out after scrolling")
        }

        var metrics = AppScrollMetrics.zero
        metrics.contentLength = 32_000
        metrics.containerLength = 160
        metrics.offset = 200
        let middleFade = AppVerticalScrollEdgeMask.strengths(metrics: metrics, fadeLength: 17)
        metrics.offset = 2_000
        expect(AppVerticalScrollEdgeMask.strengths(metrics: metrics, fadeLength: 17) == middleFade,
               "Scrolling through the middle should not change fade state")

        for size in LibraryScrollPreviewSize.allCases {
            let torrents = size.torrents(language: .english)
            expect(torrents.count == size.rawValue, "The preview must contain the selected number of rows")
            expect(Set(torrents.map(\.id)).count == torrents.count, "The preview rows must have unique identities")
            expect(torrents.allSatisfy { $0.hash.isEmpty && $0.poster.isEmpty && $0.allFiles.isEmpty },
                   "Preview rows must never carry a server hash, a remote poster, or a playable file")
        }

        print("Native library search UI: \(checks) checks passed")
    }
}
