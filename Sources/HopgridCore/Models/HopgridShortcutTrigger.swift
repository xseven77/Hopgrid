import Foundation

public enum HopgridShortcutTrigger: Codable, Equatable {
    case combo(TriggerShortcut)
    case doubleTap(TriggerModifier)

    public var displayTokens: [String] {
        switch self {
        case .combo(let shortcut):
            return shortcut.displayTokens
        case .doubleTap(let modifier):
            return [modifier.symbol, modifier.symbol]
        }
    }

    public var compactDisplay: String {
        switch self {
        case .combo(let shortcut):
            return shortcut.compactDisplay
        case .doubleTap(let modifier):
            return "\(modifier.symbol) \(modifier.symbol)"
        }
    }
}

