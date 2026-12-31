import SwiftUI

private struct SettingsSearchCategoryKey: EnvironmentKey {
    static let defaultValue: SettingsCategory? = nil
}
private struct SettingsSearchGroupKey: EnvironmentKey {
    static let defaultValue = ""
}
private struct SettingsSearchIndexingKey: EnvironmentKey {
    static let defaultValue = false
}
private struct SettingsSearchRequestKey: EnvironmentKey {
    static let defaultValue: SettingsSearchRequest? = nil
}
private struct SettingsSearchHighlightKey: EnvironmentKey {
    static let defaultValue: SettingsSearchRequest? = nil
}
private struct SettingsSearchRevealKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var settingsSearchCategory: SettingsCategory? {
        get { self[SettingsSearchCategoryKey.self] }
        set { self[SettingsSearchCategoryKey.self] = newValue }
    }
    var settingsSearchGroup: String {
        get { self[SettingsSearchGroupKey.self] }
        set { self[SettingsSearchGroupKey.self] = newValue }
    }
    var isIndexingSettings: Bool {
        get { self[SettingsSearchIndexingKey.self] }
        set { self[SettingsSearchIndexingKey.self] = newValue }
    }
    var settingsSearchRequest: SettingsSearchRequest? {
        get { self[SettingsSearchRequestKey.self] }
        set { self[SettingsSearchRequestKey.self] = newValue }
    }
    var settingsSearchHighlight: SettingsSearchRequest? {
        get { self[SettingsSearchHighlightKey.self] }
        set { self[SettingsSearchHighlightKey.self] = newValue }
    }
    var settingsSearchRevealSection: String? {
        get { self[SettingsSearchRevealKey.self] }
        set { self[SettingsSearchRevealKey.self] = newValue }
    }
}

struct SettingsSearchEntriesKey: PreferenceKey {
    static let defaultValue: [SettingsSearchEntry] = []
    static func reduce(value: inout [SettingsSearchEntry], nextValue: () -> [SettingsSearchEntry]) {
        value.append(contentsOf: nextValue())
    }
}

private struct SearchableSetting: ViewModifier {
    let title: String
    let isGroup: Bool
    @Environment(\.settingsSearchCategory) private var category
    @Environment(\.settingsSearchGroup) private var group
    @Environment(\.isIndexingSettings) private var isIndexing
    @Environment(\.settingsSearchHighlight) private var highlight
    @Environment(\.settingsSearchRevealSection) private var revealSection

    func body(content: Content) -> some View {
        if let category {
            let entry = SettingsSearchEntry(
                category: category.rawValue, group: isGroup ? "" : group,
                title: title, revealSection: revealSection, isGroup: isGroup
            )
            if isIndexing && !isGroup {
                // Do not mount editors, actions or their lifecycle callbacks in the index.
                Color.clear.frame(height: 0)
                    .preference(key: SettingsSearchEntriesKey.self, value: [entry])
            } else {
                content
                    .environment(\.settingsSearchGroup, isGroup ? title : group)
                    .id(entry.id)
                    .overlay {
                        SettingsSearchPulse(
                            revision: highlight?.entry.id == entry.id ? highlight?.revision : nil
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .background {
                        Color.clear.preference(key: SettingsSearchEntriesKey.self, value: [entry])
                    }
            }
        } else {
            content
        }
    }
}

/// A single soft breath, triggered only once the destination has scrolled into view.
private struct SettingsSearchPulse: View {
    let revision: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var intensity = 0.0

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.accentColor.opacity(0.16))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
            }
            .opacity(intensity)
            .task(id: revision) {
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) { intensity = 0 }
                guard revision != nil else { return }

                if reduceMotion {
                    intensity = 1
                    do { try await Task.sleep(for: .seconds(1)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    intensity = 0
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { intensity = 1 }
                    do { try await Task.sleep(for: .milliseconds(350)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeInOut(duration: 0.7)) { intensity = 0 }
                }
            }
    }
}

extension View {
    /// Use the visible title once. Common row builders apply this automatically.
    func searchableSetting(_ title: String) -> some View {
        modifier(SearchableSetting(title: title, isGroup: false))
    }
    func searchableSettingsGroup(_ title: String) -> some View {
        modifier(SearchableSetting(title: title, isGroup: true))
    }
}

struct SettingsSearchScrollView<Content: View>: View {
    let contentMaxWidth: CGFloat
    let content: Content

    init(contentMaxWidth: CGFloat, @ViewBuilder content: () -> Content) {
        self.contentMaxWidth = contentMaxWidth
        self.content = content()
    }
    @Environment(\.settingsSearchRequest) private var request
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlightedRequest: SettingsSearchRequest?
    @State private var availableIDs = Set<SettingsSearchEntry.ID>()

    private struct ScrollTask: Equatable {
        let revision: UUID?
        let isAvailable: Bool
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
                    .environment(\.settingsSearchHighlight, highlightedRequest)
                    .frame(maxWidth: contentMaxWidth)
                    .frame(maxWidth: .infinity)
            }
                .scrollIndicators(.automatic)
                .onPreferenceChange(SettingsSearchEntriesKey.self) { entries in
                    availableIDs = Set(entries.map(\.id))
                }
                .task(id: ScrollTask(
                    revision: request?.revision,
                    isAvailable: request.map { availableIDs.contains($0.entry.id) } ?? false
                )) {
                    highlightedRequest = nil
                    guard let request, availableIDs.contains(request.entry.id) else { return }
                    // Preferences confirm the destination has mounted, including disclosures.
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        proxy.scrollTo(request.entry.id, anchor: request.entry.isGroup ? .top : .center)
                    }
                    if !reduceMotion {
                        do { try await Task.sleep(for: .milliseconds(220)) }
                        catch { return }
                    }
                    guard !Task.isCancelled else { return }
                    highlightedRequest = request
                }
        }
    }
}
