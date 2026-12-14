import SwiftUI

// MARK: - Unified Pro Benefits Catalog (Single Source of Truth in HopgridCore)

public struct ProBenefitsCatalog: Decodable, Sendable {
    public struct LocalizedText: Decodable, Sendable, Equatable {
        public let zh: String
        public let en: String

        public func resolved(chinese: Bool) -> String {
            chinese ? zh : en
        }
    }

    public struct Hero: Decodable, Sendable {
        public let title: LocalizedText
        public let tagline: LocalizedText
        public let subtitle: LocalizedText
        public let storeTitle: LocalizedText
        public let storeSubtitle: LocalizedText
    }

    public struct Highlight: Decodable, Sendable, Identifiable {
        public let id: String
        public let symbol: String
        public let tint: String
        public let title: LocalizedText
        public let summary: LocalizedText
    }

    public struct FeaturedApp: Decodable, Sendable, Identifiable {
        public let id: String
        public let symbol: String
        public let tint: String
        public let name: LocalizedText
        public let summary: LocalizedText
    }

    public struct ComparisonRow: Decodable, Sendable, Identifiable {
        public let id: String
        public let label: LocalizedText
        public let free: Bool
        public let pro: Bool
    }

    public struct BenefitGroup: Decodable, Sendable, Identifiable {
        public struct Item: Decodable, Sendable, Identifiable {
            public let id: String
            public let zh: String
            public let en: String

            public func resolved(chinese: Bool) -> String {
                chinese ? zh : en
            }
        }

        public let id: String
        public let symbol: String
        public let tint: String?
        public let zh: String
        public let en: String
        public let items: [Item]

        public func title(chinese: Bool) -> String {
            chinese ? zh : en
        }
    }

    public let schemaVersion: Int
    public let hero: Hero
    public let highlights: [Highlight]
    public let featuredApps: [FeaturedApp]
    public let comparison: [ComparisonRow]
    public let groups: [BenefitGroup]

    public var totalFeatureCount: Int {
        groups.reduce(0) { $0 + $1.items.count }
    }

    public static let shared: ProBenefitsCatalog = {
        guard let url = HopgridStrings.bundle.url(forResource: "ProBenefits", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(ProBenefitsCatalog.self, from: data) else {
            assertionFailure("Missing or invalid ProBenefits.json in HopgridCore")
            return ProBenefitsCatalog(
                schemaVersion: 2,
                hero: Hero(
                    title: LocalizedText(zh: "Hopgrid Pro", en: "Hopgrid Pro"),
                    tagline: LocalizedText(zh: "从窗口切到标签页，再到常用轻应用", en: "Switch between windows, tabs, and mini apps"),
                    subtitle: LocalizedText(zh: "", en: ""),
                    storeTitle: LocalizedText(zh: "轻应用商店", en: "Mini App Store"),
                    storeSubtitle: LocalizedText(zh: "", en: "")
                ),
                highlights: [],
                featuredApps: [],
                comparison: [],
                groups: []
            )
        }
        return catalog
    }()

    public static func color(for tint: String?) -> Color {
        switch tint?.lowercased() {
        case "blue": return .blue
        case "cyan": return .cyan
        case "teal": return .teal
        case "indigo": return .indigo
        case "purple": return .purple
        case "orange": return .orange
        case "green": return .green
        case "pink": return .pink
        default: return .accentColor
        }
    }
}

// MARK: - Reusable Compact Benefits List (Shared with Trial Welcome & Modals)

public struct ProBenefitsCompactListView: View {
    private let catalog: ProBenefitsCatalog
    private let maxHeight: CGFloat

    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var chinese: Bool { HopgridStrings.bundle.preferredLocalizations.first?.hasPrefix("zh") == true }

    public init(catalog: ProBenefitsCatalog = .shared, maxHeight: CGFloat = 300) {
        self.catalog = catalog
        self.maxHeight = maxHeight
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(chinese ? "Pro 会员权益" : "Pro features")
                Spacer()
                Text(chinese ? "\(catalog.totalFeatureCount) 项能力" : "\(catalog.totalFeatureCount) features")
                    .monospacedDigit()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(catalog.groups) { group in
                        let accent = ProBenefitsCatalog.color(for: group.tint)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: group.symbol)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(width: 24, height: 24)
                                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text(group.title(chinese: chinese))
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .accessibilityAddTraits(.isHeader)

                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(group.items) { item in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(accent)
                                            .frame(width: 14)
                                            .accessibilityHidden(true)
                                        Text(item.resolved(chinese: chinese))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.primary.opacity(0.9))
                                            .lineSpacing(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(.leading, 4)
                                }
                            }
                        }
                        if group.id != catalog.groups.last?.id {
                            HopgridHairline()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .frame(height: maxHeight)
            .background(Color.white.opacity(dark ? 0.055 : 0.88), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(dark ? 0.09 : 0.075), lineWidth: 1)
            )
        }
    }
}

// MARK: - Full Pro Showcase (Shared across Free & Pro Settings)

public struct ProShowcase: View {
    private let showBenefits: (() -> Void)?
    private let actions: AnyView?

    init(showBenefits: (() -> Void)? = nil) {
        self.showBenefits = showBenefits
        self.actions = nil
    }

    public init<Actions: View>(showBenefits: (() -> Void)? = nil, @ViewBuilder actions: () -> Actions) {
        self.showBenefits = showBenefits
        self.actions = AnyView(actions())
    }

    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var chinese: Bool { HopgridStrings.bundle.preferredLocalizations.first?.hasPrefix("zh") == true }
    private let catalog = ProBenefitsCatalog.shared
    private let text = HopgridStrings.text
    private let download = URL(string: "https://github.com/xseven77/Hopgrid/releases/latest")!

    private var isStorePreview: Bool { showBenefits != nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            heroCard

            if isStorePreview {
                featuredAppsSection
                if let tools = catalog.groups.first(where: { $0.id == "tools" }) {
                    benefitGroupCard(tools)
                }
            } else {
                if !catalog.highlights.isEmpty {
                    highlightsSection
                }
                if !catalog.comparison.isEmpty {
                    comparisonSection
                }
                allBenefitsSection
                footerCTA
            }
        }
    }

    // MARK: - Hero Card

    private var heroCard: some View {
        card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.accentColor.opacity(dark ? 0.28 : 0.16), Color.purple.opacity(dark ? 0.18 : 0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 60, height: 60)
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 52, height: 52)
                            .shadow(color: .black.opacity(dark ? 0.32 : 0.12), radius: 6, y: 2)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(isStorePreview
                                 ? catalog.hero.storeTitle.resolved(chinese: chinese)
                                 : catalog.hero.title.resolved(chinese: chinese))
                                .font(.system(size: 20, weight: .bold))
                            Text("PRO")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    LinearGradient(colors: [.blue, .indigo], startPoint: .leading, endPoint: .trailing),
                                    in: Capsule()
                                )
                        }
                        if !isStorePreview {
                            Text(catalog.hero.tagline.resolved(chinese: chinese))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary.opacity(0.9))
                        }
                        Text(isStorePreview
                             ? catalog.hero.storeSubtitle.resolved(chinese: chinese)
                             : catalog.hero.subtitle.resolved(chinese: chinese))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HopgridHairline()

                HStack(alignment: .center, spacing: 12) {
                    if let actions {
                        actions
                    } else {
                        downloadButton
                    }

                    Spacer(minLength: 8)

                    if let showBenefits {
                        Button(action: showBenefits) {
                            HStack(spacing: 4) {
                                Text(text("pro.more"))
                                    .font(.system(size: 12, weight: .medium))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.11), in: Capsule())
                        }
                        .buttonStyle(.pointerPlain)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [
                        Color.blue.opacity(dark ? 0.16 : 0.09),
                        Color.indigo.opacity(dark ? 0.08 : 0.04),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    // MARK: - Highlights (3-Column Cards)

    private var highlightsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: chinese ? "核心升级" : "Core upgrades",
                trailing: nil
            )
            HStack(alignment: .top, spacing: 10) {
                ForEach(catalog.highlights) { item in
                    let accent = ProBenefitsCatalog.color(for: item.tint)
                    card {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 34, height: 34)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title.resolved(chinese: chinese))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(item.summary.resolved(chinese: chinese))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Featured Apps (Store Preview)

    private var featuredAppsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: text("pro.preview"), trailing: nil)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(catalog.featuredApps) { app in
                    let accent = ProBenefitsCatalog.color(for: app.tint)
                    card {
                        HStack(spacing: 12) {
                            Image(systemName: app.symbol)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 38, height: 38)
                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name.resolved(chinese: chinese))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(app.summary.resolved(chinese: chinese))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(1.5)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: - Free vs Pro Comparison Matrix

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: chinese ? "版本对比" : "Free vs Pro",
                trailing: nil
            )
            card {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text(chinese ? "功能特性" : "Capability")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Free")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .center)
                        Text("Pro")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 56, alignment: .center)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(dark ? 0.035 : 0.025))

                    ForEach(Array(catalog.comparison.enumerated()), id: \.element.id) { index, row in
                        HopgridHairline()
                        HStack(spacing: 12) {
                            Text(row.label.resolved(chinese: chinese))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            comparisonMark(included: row.free, accented: false)
                                .frame(width: 56, alignment: .center)
                            comparisonMark(included: row.pro, accented: true)
                                .frame(width: 56, alignment: .center)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9.5)
                        .background(index % 2 == 1 ? Color.primary.opacity(dark ? 0.018 : 0.012) : Color.clear)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func comparisonMark(included: Bool, accented: Bool) -> some View {
        if included {
            Image(systemName: accented ? "checkmark.circle.fill" : "checkmark")
                .font(.system(size: accented ? 13 : 11, weight: .bold))
                .foregroundStyle(accented ? Color.accentColor : .secondary)
        } else {
            Text("—")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.45))
        }
    }

    // MARK: - All Grouped Benefits

    private var allBenefitsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: text("sidebar.benefits"),
                trailing: String(format: text("pro.count"), catalog.totalFeatureCount)
            )
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(catalog.groups) { group in
                    benefitGroupCard(group)
                }
            }
        }
    }

    private func benefitGroupCard(_ group: ProBenefitsCatalog.BenefitGroup) -> some View {
        let accent = ProBenefitsCatalog.color(for: group.tint)
        return card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    Image(systemName: group.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 26, height: 26)
                        .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    Text(group.title(chinese: chinese))
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer(minLength: 4)
                    Text("\(group.items.count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(group.items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(accent)
                                .frame(width: 13)
                            Text(item.resolved(chinese: chinese))
                                .font(.system(size: 12))
                                .foregroundStyle(.primary.opacity(0.88))
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Footer CTA

    @ViewBuilder
    private var footerCTA: some View {
        if actions == nil {
            card {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(text("pro.download.hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    downloadButton
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: - Helpers

    private var downloadButton: some View {
        Link(destination: download) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(text("Download Hopgrid Pro"))
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.pointerPlain)
        .help(text("pro.download.hint"))
    }

    private func sectionHeader(title: String, trailing: String?) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return content()
            .background(Color.white.opacity(dark ? 0.055 : 0.88))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(dark ? 0.09 : 0.075), lineWidth: 1))
    }
}
