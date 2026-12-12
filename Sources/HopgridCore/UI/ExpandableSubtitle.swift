import SwiftUI

private struct SubtitleHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct SubtitleFullHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Single-line secondary text that shows an inline "查看全部 / 收起" toggle only when the text is actually truncated.
struct ExpandableSubtitle: View {
    let text: String
    var font: Font = .system(size: 11.5)

    @State private var isExpanded = false
    @State private var shownHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var isTruncated: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
                .font(font)
                .foregroundStyle(.secondary)
                .lineLimit(isExpanded ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: SubtitleHeightKey.self, value: geo.size.height)
                    }
                )
                .background(
                    // Hidden unrestricted copy measures the natural (fully wrapped) height at the same width
                    Text(text)
                        .font(font)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: SubtitleFullHeightKey.self, value: geo.size.height)
                            }
                        )
                )
                .onPreferenceChange(SubtitleHeightKey.self) { shownHeight = $0 }
                .onPreferenceChange(SubtitleFullHeightKey.self) { fullHeight = $0 }

            if isTruncated || isExpanded {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(isExpanded ? HopgridStrings.text("Collapse") : HopgridStrings.text("Show all"))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.pointerPlain)
            }
        }
    }
}
