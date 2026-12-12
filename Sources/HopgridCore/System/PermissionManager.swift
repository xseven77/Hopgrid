import AppKit
import ApplicationServices
import CoreGraphics

enum PermissionManager {
    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestAccessibilityIfNeeded(prompt: Bool = true) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static var isScreenRecordingGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenRecordingIfNeeded() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        return CGRequestScreenCaptureAccess()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openFilesAndFoldersSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Checks whether all configured launcher folders (that currently exist on disk) are readable without TCC denial.
    static func areLauncherFoldersReadable(_ folders: [String]) -> Bool {
        let fm = FileManager.default
        let existingPaths = folders
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { fm.fileExists(atPath: $0) }
        guard !existingPaths.isEmpty else { return true }
        for path in existingPaths {
            if (try? fm.contentsOfDirectory(atPath: path)) == nil {
                return false
            }
        }
        return true
    }

    /// Resets Hopgrid's TCC permissions AFTER the app cleanly exits (avoiding CGEventTap/tccd lockups
    /// and stale per-process TCC caches), then automatically relaunches Hopgrid to the onboarding guide.
    @MainActor
    static func resetAllPermissionsAndRelaunch() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.qiimac.Hopgrid"
        let bundlePath = Bundle.main.bundleURL.path

        let script = """
        #!/bin/bash
        sleep 0.6
        /usr/bin/tccutil reset Accessibility "$1" >/dev/null 2>&1 || true
        /usr/bin/tccutil reset ScreenCapture "$1" >/dev/null 2>&1 || true
        /usr/bin/open "$2"
        /bin/rm -f "$0"
        """

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hopgrid-reset-tcc-\(UUID().uuidString).sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [scriptURL.path, bundleID, bundlePath]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.terminate(nil)
            }
        } catch {
            // Fallback: open Accessibility settings manually
            openAccessibilitySettings()
        }
    }
}
