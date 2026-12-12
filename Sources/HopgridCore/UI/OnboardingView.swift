import AppKit
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var store: SwitcherStore
    let onRefreshPermissions: () -> Void
    let onResetPermissions: () -> Void
    let onFinish: (_ launchSwitcher: Bool) -> Void

    @State private var isResettingPermissions: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var canvasBackground: Color {
        isDark
            ? Color(nsColor: .windowBackgroundColor)
            : Color(red: 0.962, green: 0.966, blue: 0.976)
    }

    private var cardBackground: Color {
        isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.90)
    }

    private var hairlineColor: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.075)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 72, height: 72)

                Text(HopgridStrings.text("Welcome to Hopgrid"))
                    .font(.system(size: 22, weight: .bold))

                Text(HopgridStrings.text("Grant access to switch between apps and windows."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.top, 34)
            .padding(.bottom, 22)

            // Step Cards
            VStack(spacing: 12) {
                stepCard(
                    stepNumber: 1,
                    title: HopgridStrings.text("Accessibility"),
                    tag: HopgridStrings.text("Required"),
                    tagColor: .red,
                    description: HopgridStrings.text("Use global shortcuts, list windows, and focus or close the selected window."),
                    granted: store.hasAccessibilityPermission,
                    buttonTitle: store.hasAccessibilityPermission ? HopgridStrings.text("Granted") : HopgridStrings.text("Grant access")
                ) {
                    PermissionManager.requestAccessibilityIfNeeded(prompt: true)
                    PermissionManager.openAccessibilitySettings()
                }

                stepCard(
                    stepNumber: 2,
                    title: HopgridStrings.text("Screen Recording"),
                    tag: HopgridStrings.text("Recommended"),
                    tagColor: .accentColor,
                    description: HopgridStrings.text("ScreenCaptureKit renders window previews locally."),
                    granted: store.hasScreenRecordingPermission,
                    buttonTitle: store.hasScreenRecordingPermission ? HopgridStrings.text("Granted") : HopgridStrings.text("Grant access")
                ) {
                    PermissionManager.requestScreenRecordingIfNeeded()
                    PermissionManager.openScreenRecordingSettings()
                }

                // Unsigned / ad-hoc update notice + 1-click reset & re-authorize
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.orange)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(HopgridStrings.text("Permissions enabled but the app still asks?"))
                            .font(.system(size: 12, weight: .semibold))
                        Text(HopgridStrings.text("Reset existing permissions and restart to grant access again."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 6)

                    Button {
                        guard !isResettingPermissions else { return }
                        isResettingPermissions = true
                        onResetPermissions()
                    } label: {
                        HStack(spacing: 4) {
                            if isResettingPermissions {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.7)
                                    .frame(width: 11, height: 11)
                            } else {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(isResettingPermissions ? HopgridStrings.text("Restarting…") : HopgridStrings.text("Reset and restart"))
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.orange.opacity(0.16)))
                        .foregroundStyle(.orange)
                    }
                    .buttonStyle(.pointerPlain)
                    .disabled(isResettingPermissions)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color.orange.opacity(isDark ? 0.10 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
                )
            }
            .padding(.horizontal, 26)

            Spacer()

            HopgridHairline()

            // Footer Bar
            HStack {
                if store.hasAccessibilityPermission {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(store.hasScreenRecordingPermission ? HopgridStrings.text("All core permissions are ready") : HopgridStrings.text("Required permissions are ready. Screen recording is optional."))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(HopgridStrings.text("Waiting for Accessibility access…"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if !store.hasAccessibilityPermission {
                    Button(HopgridStrings.text("Later")) {
                        onFinish(false)
                    }
                    .buttonStyle(.pointerPlain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 8)
                }

                Button {
                    onFinish(store.hasAccessibilityPermission)
                } label: {
                    Text(store.hasAccessibilityPermission ? HopgridStrings.text("Get started with Hopgrid") : HopgridStrings.text("Check again"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(
                            Capsule().fill(store.hasAccessibilityPermission ? Color.accentColor : Color.secondary.opacity(0.6))
                        )
                }
                .buttonStyle(.pointerPlain)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
        }
        .ignoresSafeArea()
        .frame(width: 580, height: 510)
        .background(canvasBackground)
        .onAppear {
            onRefreshPermissions()
        }
    }

    private func stepCard(
        stepNumber: Int,
        title: String,
        tag: String,
        tagColor: Color,
        description: String,
        granted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(granted ? Color.green : Color.accentColor.opacity(0.14))
                    .frame(width: 28, height: 28)
                if granted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text("\(stepNumber)")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(tag)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tagColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(tagColor.opacity(0.13), in: Capsule())
                    if granted {
                        Text(HopgridStrings.text("Enabled"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                    }
                }
                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button(action: action) {
                Text(buttonTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(granted ? Color.green.opacity(0.14) : Color.accentColor)
                    )
                    .foregroundStyle(granted ? Color.green : Color.white)
            }
            .buttonStyle(.pointerPlain)
            .disabled(granted)
        }
        .padding(14)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(granted ? Color.green.opacity(0.35) : hairlineColor, lineWidth: 1)
        )
    }
}
