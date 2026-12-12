import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

public enum TriggerModifier: String, Codable, CaseIterable, Identifiable {
    case control
    case option
    case command

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        }
    }

    public var cgEventFlag: CGEventFlags {
        switch self {
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .command: return .maskCommand
        }
    }

    public var nsEventFlag: NSEvent.ModifierFlags {
        switch self {
        case .control: return .control
        case .option: return .option
        case .command: return .command
        }
    }

    public static func from(nsFlags: NSEvent.ModifierFlags) -> [TriggerModifier] {
        var result: [TriggerModifier] = []
        if nsFlags.contains(.control) { result.append(.control) }
        if nsFlags.contains(.option) { result.append(.option) }
        if nsFlags.contains(.command) { result.append(.command) }
        return result
    }
}

public struct TriggerShortcut: Codable, Equatable {
    public init(keyCode: Int, modifiers: [TriggerModifier]) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var keyCode: Int
    public var modifiers: [TriggerModifier]

    public static let defaultTrigger = TriggerShortcut(keyCode: kVK_Tab, modifiers: [.option])
    public static let defaultLauncherTrigger = TriggerShortcut(keyCode: kVK_Space, modifiers: [.option])

    public var normalizedModifiers: [TriggerModifier] {
        let ordered = TriggerModifier.allCases.filter { modifiers.contains($0) }
        return ordered.isEmpty ? [.option] : ordered
    }

    public var primaryModifier: TriggerModifier {
        if normalizedModifiers.contains(.option) { return .option }
        return normalizedModifiers.first ?? .option
    }

    public var displayTokens: [String] {
        normalizedModifiers.map(\.symbol) + [KeyCodeFormatter.displayLabel(for: keyCode)]
    }

    public var reverseDisplayTokens: [String] {
        normalizedModifiers.map(\.symbol) + ["⇧", KeyCodeFormatter.displayLabel(for: keyCode)]
    }

    public var compactDisplay: String {
        (normalizedModifiers.map(\.symbol) + [KeyCodeFormatter.compactLabel(for: keyCode)]).joined(separator: " + ")
    }

    public var holdModifierHint: String {
        HopgridStrings.text("Release ") + normalizedModifiers.map(\.symbol).joined()
    }

    public var nsModifierMask: NSEvent.ModifierFlags {
        normalizedModifiers.reduce(into: NSEvent.ModifierFlags()) { mask, mod in
            mask.insert(mod.nsEventFlag)
        }
    }

    public func matches(keyCode: Int, flags: CGEventFlags) -> Bool {
        guard keyCode == self.keyCode else { return false }
        let required = normalizedModifiers
        for mod in TriggerModifier.allCases {
            let isPressed = flags.contains(mod.cgEventFlag)
            let shouldBePressed = required.contains(mod)
            if isPressed != shouldBePressed {
                return false
            }
        }
        return true
    }

    public func areHoldModifiersDown(_ flags: CGEventFlags) -> Bool {
        normalizedModifiers.allSatisfy { flags.contains($0.cgEventFlag) }
    }
}

enum PanelShortcutSlot: String, CaseIterable, Identifiable {
    case cycleWindow
    case close
    case minimize
    case quitApp
    case openSettings
    case togglePin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cycleWindow: return HopgridStrings.text("Cycle windows (L2)")
        case .close: return HopgridStrings.text("Close selected window")
        case .minimize: return HopgridStrings.text("Minimize or restore selected window")
        case .quitApp: return HopgridStrings.text("Quit selected app")
        case .openSettings: return HopgridStrings.text("Open Hopgrid Settings")
        case .togglePin: return HopgridStrings.text("Pin or unpin panel")
        }
    }
}

struct HotkeyBindings: Codable, Equatable {
    var trigger: TriggerShortcut = .defaultTrigger
    var launcherTrigger: TriggerShortcut = .defaultLauncherTrigger
    var launcherEnabled: Bool = true
    var cycleWindowKeyCode: Int = kVK_ANSI_Grave
    var closeKeyCode: Int = kVK_ANSI_W
    var minimizeKeyCode: Int = kVK_ANSI_M
    var quitAppKeyCode: Int = kVK_ANSI_Q
    var openSettingsKeyCode: Int = kVK_ANSI_Comma
    var togglePinKeyCode: Int = kVK_ANSI_P
    var doubleTapModifierToPin: Bool = true

    static let `default` = HotkeyBindings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trigger = try c.decodeIfPresent(TriggerShortcut.self, forKey: .trigger) ?? .defaultTrigger
        launcherTrigger = try c.decodeIfPresent(TriggerShortcut.self, forKey: .launcherTrigger) ?? .defaultLauncherTrigger
        launcherEnabled = try c.decodeIfPresent(Bool.self, forKey: .launcherEnabled) ?? true
        cycleWindowKeyCode = try c.decodeIfPresent(Int.self, forKey: .cycleWindowKeyCode) ?? kVK_ANSI_Grave
        closeKeyCode = try c.decodeIfPresent(Int.self, forKey: .closeKeyCode) ?? kVK_ANSI_W
        minimizeKeyCode = try c.decodeIfPresent(Int.self, forKey: .minimizeKeyCode) ?? kVK_ANSI_M
        quitAppKeyCode = try c.decodeIfPresent(Int.self, forKey: .quitAppKeyCode) ?? kVK_ANSI_Q
        openSettingsKeyCode = try c.decodeIfPresent(Int.self, forKey: .openSettingsKeyCode) ?? kVK_ANSI_Comma
        togglePinKeyCode = try c.decodeIfPresent(Int.self, forKey: .togglePinKeyCode) ?? kVK_ANSI_P
        doubleTapModifierToPin = try c.decodeIfPresent(Bool.self, forKey: .doubleTapModifierToPin) ?? true
    }

    func keyCode(for slot: PanelShortcutSlot) -> Int {
        switch slot {
        case .cycleWindow: return cycleWindowKeyCode
        case .close: return closeKeyCode
        case .minimize: return minimizeKeyCode
        case .quitApp: return quitAppKeyCode
        case .openSettings: return openSettingsKeyCode
        case .togglePin: return togglePinKeyCode
        }
    }

    mutating func setKeyCode(_ code: Int, for slot: PanelShortcutSlot) {
        switch slot {
        case .cycleWindow: cycleWindowKeyCode = code
        case .close: closeKeyCode = code
        case .minimize: minimizeKeyCode = code
        case .quitApp: quitAppKeyCode = code
        case .openSettings: openSettingsKeyCode = code
        case .togglePin: togglePinKeyCode = code
        }
    }

    func conflictingSlot(for keyCode: Int, excluding targetSlot: PanelShortcutSlot) -> PanelShortcutSlot? {
        for slot in PanelShortcutSlot.allCases where slot != targetSlot {
            if self.keyCode(for: slot) == keyCode {
                return slot
            }
        }
        return nil
    }
}

enum KeyCodeFormatter {
    static func isReservedNavigationKey(_ keyCode: Int) -> Bool {
        switch keyCode {
        case kVK_Escape,
             kVK_Return,
             kVK_ANSI_KeypadEnter,
             kVK_LeftArrow,
             kVK_RightArrow,
             kVK_UpArrow,
             kVK_DownArrow,
             kVK_Tab:
            return true
        default:
            return false
        }
    }

    static func menuKeyEquivalent(for keyCode: Int) -> String {
        switch keyCode {
        case kVK_Tab: return "\t"
        case kVK_Space: return " "
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Grave: return "`"
        default:
            let label = compactLabel(for: keyCode)
            return label.count == 1 ? label.lowercased() : ""
        }
    }

    static func displayLabel(for keyCode: Int) -> String {
        if keyCode == kVK_ANSI_Grave {
            return "· / `"
        }
        return compactLabel(for: keyCode)
    }

    static func compactLabel(for keyCode: Int) -> String {
        switch keyCode {
        case kVK_Tab: return "Tab"
        case kVK_Space: return "Space"
        case kVK_Return, kVK_ANSI_KeypadEnter: return "↩"
        case kVK_Escape: return "Esc"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_ANSI_Grave: return "·"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }
}
