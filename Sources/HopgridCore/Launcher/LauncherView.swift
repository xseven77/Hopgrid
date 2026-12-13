import AppKit
import SwiftUI

struct LauncherView: View {
    @ObservedObject var store: LauncherStore
    @ObservedObject var settings = AppSettings.shared
    var onCardFrameChanged: ((CGRect) -> Void)? = nil

    @Namespace private var categoryNamespace
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var isBottomUp: Bool { settings.launcherPosition.isBottomUpLayout }

    var body: some View {
        let cardCornerRadius: CGFloat = 14

        VStack(spacing: 0) {
            if isBottomUp {
                actionFooterBar

                HopgridHairline(inset: 16, opacity: isDark ? 0.07 : 0.05)

                if store.isExpanded {
                    expandedResultsBody
                        .transition(.opacity)
                } else {
                    compactRecentBody
                        .transition(.opacity)
                }

                HopgridHairline(inset: 0, opacity: isDark ? 0.09 : 0.06)

                searchInputHeader
            } else {
                searchInputHeader

                HopgridHairline(inset: 0, opacity: isDark ? 0.09 : 0.06)

                if store.isExpanded {
                    expandedResultsBody
                        .transition(.opacity)
                } else {
                    compactRecentBody
                        .transition(.opacity)
                }

                HopgridHairline(inset: 16, opacity: isDark ? 0.07 : 0.05)

                actionFooterBar
            }
        }
        .frame(width: 680)
        .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .hopgridGlassSurface(style: settings.windowStyle, intensity: settings.glassIntensity, isDark: isDark, cornerRadius: cardCornerRadius)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        onCardFrameChanged?(geo.frame(in: .named("LauncherRootSpace")))
                    }
                    .onChange(of: geo.frame(in: .named("LauncherRootSpace"))) { _, newFrame in
                        onCardFrameChanged?(newFrame)
                    }
            }
        )
        .animation(.easeOut(duration: 0.2), value: settings.windowStyle)
        .padding(.horizontal, 36)
        .padding(.vertical, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isBottomUp ? .bottom : .top)
        .coordinateSpace(name: "LauncherRootSpace")
    }

    // MARK: - Search Header

    private var searchInputHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)

            LauncherSearchField(
                text: $store.query,
                placeholder: HopgridApplication.extensions?.launcherSearchPlaceholder
                    ?? HopgridStrings.text("Search apps or files"),
                onSubmit: { store.openSelected() }
            )
            .frame(height: 24)

            if store.isIndexing {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
            }

            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary.opacity(0.8))
                }
                .buttonStyle(.pointerPlain)
                .pointerCursor()
            } else {
                HopgridKeycap(text: "ESC", isDark: isDark)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
    }

    // MARK: - Compact Empty-Query Body (Recent / Quick Apps)

    private var compactRecentBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(HopgridStrings.text("Quick launch"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(HopgridStrings.format("Indexed %d apps · %d files", store.indexedAppCount, store.indexedFileCount))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.8))
            }

            HStack(spacing: 8) {
                ForEach(Array(store.recentApps.enumerated()), id: \.element.id) { index, item in
                    let isSelected = index == store.selectedIndex
                    HStack(spacing: 7) {
                        Image(nsImage: item.icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 22, height: 22)
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                isSelected
                                    ? Color.accentColor.opacity(isDark ? 0.24 : 0.14)
                                    : Color.primary.opacity(isDark ? 0.07 : 0.045)
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected
                                    ? Color.accentColor.opacity(0.55)
                                    : Color.primary.opacity(isDark ? 0.09 : 0.06),
                                lineWidth: 0.8
                            )
                    )
                    .onContinuousHover { phase in
                        if case .active = phase, settings.hoverToSelect {
                            store.selectFromPointer(at: index)
                        }
                    }
                    .materialWaveTap(cornerRadius: 10, isDark: isDark, actionDelay: 0.04) {
                        store.openItem(item)
                    }
                    .pointerCursor()
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 76)
    }

    // MARK: - Expanded Search Results Body

    private var expandedResultsBody: some View {
        VStack(spacing: 0) {
            if isBottomUp {
                resultsListContent
                categoryPillBar
            } else {
                categoryPillBar
                resultsListContent
            }
        }
    }

    private var categoryPillBar: some View {
        HStack(spacing: 6) {
            ForEach(store.availableCategories) { category in
                let isSelected = store.selectedCategory == category
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                        store.selectedCategory = category
                    }
                } label: {
                    Text(HopgridStrings.text(category.title))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.primary.opacity(isDark ? 0.14 : 0.08))
                                    .matchedGeometryEffect(id: "launcherCategoryPill", in: categoryNamespace)
                            }
                        }
                }
                .buttonStyle(.pointerPlain)
                .pointerCursor()
            }

            Spacer()

            Text(HopgridStrings.format("%d results", store.results.count))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .frame(height: 36)
    }

    @ViewBuilder
    private var resultsListContent: some View {
        if store.results.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary.opacity(0.5))
                Text(HopgridStrings.format("No apps or files matching \"%@\"", store.query))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 332)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(store.results.enumerated()), id: \.element.id) { index, item in
                            launcherRow(item: item, index: index, isSelected: index == store.selectedIndex)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
                .frame(height: 332)
                .onChange(of: store.selectedIndex) { _, newIdx in
                    if store.results.indices.contains(newIdx) {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(store.results[newIdx].id, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func launcherRow(item: LauncherResultItem, index: Int, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: item.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 10)

            if let shortcutHint = item.shortcutHint, !shortcutHint.isEmpty {
                HopgridKeycap(text: shortcutHint, isDark: isDark)
            }

            Text(item.badge)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule().fill(
                        isSelected
                            ? Color.accentColor.opacity(isDark ? 0.22 : 0.14)
                            : Color.primary.opacity(isDark ? 0.08 : 0.05)
                    )
                )

            if isSelected {
                HopgridKeycap(text: "↩", isDark: isDark)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    isSelected
                        ? Color.primary.opacity(isDark ? 0.13 : 0.075)
                        : Color.clear
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.primary.opacity(isDark ? 0.18 : 0.10)
                        : Color.clear,
                    lineWidth: 0.8
                )
        )
        .onContinuousHover { phase in
            if case .active = phase, settings.hoverToSelect {
                store.selectFromPointer(at: index)
            }
        }
        .materialWaveTap(cornerRadius: 12, isDark: isDark, actionDelay: 0.04) {
            store.openItem(item)
        }
        .pointerCursor()
    }

    // MARK: - HapiGo-style Keyboard Action Bar

    private var actionFooterBar: some View {
        HStack(spacing: 12) {
            HopgridHintChips(keys: ["↩"], label: HopgridStrings.text("Open"), isDark: isDark)

            if store.selectedItem?.previewableFileURL != nil {
                HopgridHintChips(keys: ["⌘ + Y"], label: HopgridStrings.text("Preview"), isDark: isDark)
            }
            if store.selectedItem?.fileURL != nil {
                HopgridHintChips(keys: ["⌘ + ↩"], label: HopgridStrings.text("Finder"), isDark: isDark)
                HopgridHintChips(keys: ["⌘ + C"], label: HopgridStrings.text("Copy path"), isDark: isDark)
            }

            Spacer(minLength: 12)

            if let toast = store.toastMessage {
                Text(toast)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .transition(.opacity)
            } else {
                if store.isExpanded {
                    HopgridHintChips(keys: ["←", "→"], label: HopgridStrings.text("Category"), isDark: isDark)
                    HopgridHintChips(keys: ["↑", "↓"], label: HopgridStrings.text("Select"), isDark: isDark)
                } else {
                    HopgridHintChips(keys: ["←", "→"], label: HopgridStrings.text("Select"), isDark: isDark)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 38)
    }
}


// MARK: - Native NSSearchField (semantically opts out of macOS AutoFill 322x251 popover!)

private final class CleanSearchField: NSSearchField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.initialFirstResponder = self
        if window.isKeyWindow {
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let editor = currentEditor() as? NSTextView {
            Self.disableSystemPopovers(on: editor)
        }
        return ok
    }

    static func disableSystemPopovers(on editor: NSTextView) {
        editor.isAutomaticTextCompletionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        if #available(macOS 14.0, *) {
            editor.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            editor.writingToolsBehavior = .none
        }
    }
}

private struct LauncherSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> CleanSearchField {
        let field = CleanSearchField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isAutomaticTextCompletionEnabled = false
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        if let cell = field.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
            cell.cancelButtonCell = nil
        }
        field.font = NSFont.systemFont(ofSize: 17, weight: .regular)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ nsView: CleanSearchField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: LauncherSearchField

        init(_ parent: LauncherSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
