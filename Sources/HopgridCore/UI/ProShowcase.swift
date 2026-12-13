import SwiftUI

/// The Free build ships a public copy of the Pro trial's bilingual feature catalog.
private struct ProBenefitGroup: Decodable, Identifiable {
    struct Item: Decodable, Identifiable {
        let id, zh, en: String
    }
    let id, symbol, zh, en: String
    let items: [Item]

    static let all: [Self] = {
        guard let url = HopgridStrings.bundle.url(forResource: "ProBenefits", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let groups = try? JSONDecoder().decode([Self].self, from: data) else {
            assertionFailure("Missing or invalid ProBenefits.json")
            return []
        }
        return groups
    }()
}

public struct ProShowcase: View {
    private let showBenefits: (() -> Void)?
    private let actions: AnyView?

    init(showBenefits: (() -> Void)? = nil) {
        self.showBenefits = showBenefits
        actions = nil
    }

    public init<Actions: View>(showBenefits: (() -> Void)? = nil, @ViewBuilder actions: () -> Actions) {
        self.showBenefits = showBenefits
        self.actions = AnyView(actions())
    }

    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var chinese: Bool { HopgridStrings.bundle.preferredLocalizations.first?.hasPrefix("zh") == true }
    private let groups = ProBenefitGroup.all
    private let text = HopgridStrings.text
    private let download = URL(string: "https://github.com/xseven77/Hopgrid/releases/latest")!

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if showBenefits != nil {
                caption(text("pro.preview"))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    tile("character.bubble", .blue, text("pro.translate"), "pro.translate.detail")
                    tile("chevron.left.forwardslash.chevron.right", .teal, "IT-Tools", "pro.it")
                    tile("curlybraces", .indigo, "CyberChef", "pro.cyber")
                    tile("flowchart", .orange, "Draw.io", "pro.draw")
                }
                .padding(.top, -10)
                if let tools = groups.first(where: { $0.id == "tools" }) {
                    features(tools)
                }
            } else {
                HStack {
                    caption(text("sidebar.benefits"))
                    Spacer()
                    Text(String(format: text("pro.count"), groups.reduce(0) { $0 + $1.items.count }))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                VStack(spacing: 12) {
                    ForEach(groups) { group in features(group) }
                }
                .padding(.top, -10)
                if let actions {
                    actions
                } else {
                    HStack {
                        Text(text("pro.download.hint")).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        downloadButton
                    }
                }
            }
        }
    }

    private var header: some View {
        card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 58, height: 58).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(showBenefits == nil ? "Hopgrid Pro" : text("pro.store.title"))
                            .font(.system(size: 21, weight: .bold))
                        Text(text(showBenefits == nil ? "pro.intro" : "pro.store.intro"))
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    if let actions {
                        actions
                        Spacer(minLength: 0)
                    } else {
                        downloadButton
                    }
                    if let showBenefits {
                        Button(action: showBenefits) {
                            HStack(spacing: 4) {
                                Text(text("pro.more"))
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            }
                        }
                        .buttonStyle(.link)
                    }
                }
                .padding(.leading, actions == nil ? 72 : 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.blue.opacity(dark ? 0.17 : 0.1), .indigo.opacity(0.04), .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private var downloadButton: some View {
        Link(destination: download) {
            Label(text("Download Hopgrid Pro"), systemImage: "arrow.down.circle")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 4)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .help(text("pro.download.hint"))
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary).padding(.leading, 4)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return content()
            .background(Color.white.opacity(dark ? 0.055 : 0.88))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(dark ? 0.09 : 0.075)))
    }

    private func tile(_ symbol: String, _ color: Color, _ name: String, _ detail: String) -> some View {
        card {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.system(size: 13.5, weight: .semibold))
                    Text(text(detail)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        }
    }

    private func features(_ group: ProBenefitGroup) -> some View {
        card {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    Image(systemName: group.symbol).foregroundStyle(Color.accentColor).frame(width: 18)
                    Text(chinese ? group.zh : group.en)
                }
                .font(.system(size: 14, weight: .semibold))
                ForEach(group.items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.accentColor).frame(width: 18)
                        Text(chinese ? item.zh : item.en)
                            .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
