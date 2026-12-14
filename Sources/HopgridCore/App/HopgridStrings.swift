import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en = "en"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return HopgridStrings.text("System")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

public extension Notification.Name {
    static let hopgridLanguageDidChange = Notification.Name("hopgridLanguageDidChange")
}

public enum HopgridStrings {
    static let languageDefaultsKey = "appLanguage"

    public static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Hopgrid"
    }

    public static let bundle: Bundle = {
        if let url = Bundle.main.url(forResource: "Hopgrid_HopgridCore", withExtension: "bundle"),
           let resources = Bundle(url: url) { return resources }
        return Bundle.module
    }()

    public static var currentLanguage: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: languageDefaultsKey) ?? AppLanguage.system.rawValue
        return AppLanguage(rawValue: raw) ?? .system
    }

    public static var effectiveLanguageCode: String {
        switch currentLanguage {
        case .zhHans:
            return "zh-Hans"
        case .en:
            return "en"
        case .system:
            if let preferred = Locale.preferredLanguages.first, preferred.hasPrefix("zh") {
                return "zh-Hans"
            }
            return "en"
        }
    }

    public static var isChinese: Bool {
        effectiveLanguageCode.hasPrefix("zh")
    }

    public static var locale: Locale {
        Locale(identifier: isChinese ? "zh_Hans_CN" : "en_US")
    }

    public static func formatDateTime(
        _ date: Date,
        dateStyle: DateFormatter.Style = .medium,
        timeStyle: DateFormatter.Style = .short
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter.string(from: date)
    }

    public static func formatShortTime(_ date: Date) -> String {
        formatDateTime(date, dateStyle: .none, timeStyle: .short)
    }

    public static func localizedBundle(in baseBundle: Bundle) -> Bundle {
        let code = effectiveLanguageCode
        if let path = baseBundle.path(forResource: code, ofType: "lproj"),
           let localized = Bundle(path: path) {
            return localized
        }
        if code.hasPrefix("zh"),
           let path = baseBundle.path(forResource: "zh-Hans", ofType: "lproj"),
           let localized = Bundle(path: path) {
            return localized
        }
        if let path = baseBundle.path(forResource: "en", ofType: "lproj"),
           let localized = Bundle(path: path) {
            return localized
        }
        return baseBundle
    }

    public static func text(_ key: String) -> String {
        localizedBundle(in: bundle).localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: effectiveLanguageCode), arguments: args)
    }

    public static func pick(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }
}
