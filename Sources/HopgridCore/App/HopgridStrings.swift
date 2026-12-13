import Foundation

public enum HopgridStrings {
    public static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Hopgrid"
    }

    public static let bundle: Bundle = {
        if let url = Bundle.main.url(forResource: "Hopgrid_HopgridCore", withExtension: "bundle"),
           let resources = Bundle(url: url) { return resources }
        return Bundle.module
    }()

    public static func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: args)
    }
}
