import AppKit
import SwiftUI

// MARK: - Shared Liquid Glass / Frosted Glass Surface Modifier

struct HopgridGlassSurfaceModifier: ViewModifier {
    let style: WindowStyle
    let intensity: Double
    let isDark: Bool
    var customCornerRadius: CGFloat? = nil

    private var clampedIntensity: Double {
        min(max(intensity, 0), 1)
    }

    func body(content: Content) -> some View {
        switch style {
        case .frosted:
            let radius = customCornerRadius ?? 20
            let material: NSVisualEffectView.Material = clampedIntensity < 0.35
                ? .underWindowBackground
                : (clampedIntensity < 0.72 ? .hudWindow : .popover)
            let veilOpacity = clampedIntensity * (isDark ? 0.52 : 0.62)

            content
                .background(
                    ZStack {
                        VisualEffectBackground(material: material, blendingMode: .behindWindow)
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        if veilOpacity > 0.01 {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(Color(nsColor: .windowBackgroundColor).opacity(veilOpacity))
                        }
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(
                                isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                                lineWidth: 1
                            )
                    }
                )
                .shadow(color: .black.opacity(isDark ? 0.38 : 0.16), radius: 14, y: 6)
                .shadow(color: .black.opacity(isDark ? 0.18 : 0.06), radius: 3, y: 1)

        case .liquidGlass:
            let radius = customCornerRadius ?? 28
            if #available(macOS 26.0, *) {
                let tintBase: Color = isDark ? .black : .white
                let glass: Glass = {
                    if clampedIntensity < 0.50 {
                        // 0%..50%: ultra-clear Liquid Glass with gentle legibility tint
                        let tintAlpha = clampedIntensity * 0.70
                        return tintAlpha > 0.01 ? .clear.tint(tintBase.opacity(tintAlpha)) : .clear
                    } else {
                        // 50%..100%: richer regular Liquid Glass with deeper contrast
                        let tintAlpha = (clampedIntensity - 0.50) * 0.85
                        return tintAlpha > 0.01 ? .regular.tint(tintBase.opacity(tintAlpha)) : .regular
                    }
                }()

                GlassEffectContainer {
                    content
                        .glassEffect(glass, in: .rect(cornerRadius: radius))
                }
            } else {
                let veilOpacity = clampedIntensity * (isDark ? 0.45 : 0.55)
                content
                    .background(
                        ZStack {
                            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                            if veilOpacity > 0.01 {
                                RoundedRectangle(cornerRadius: radius, style: .continuous)
                                    .fill(Color(nsColor: .windowBackgroundColor).opacity(veilOpacity))
                            }
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: isDark
                                            ? [Color.white.opacity(0.45), Color.white.opacity(0.10), Color.white.opacity(0.25)]
                                            : [Color.white.opacity(0.90), Color.white.opacity(0.25), Color.white.opacity(0.65)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.2
                                )
                        }
                    )
                    .shadow(color: .black.opacity(isDark ? 0.30 : 0.12), radius: 16, y: 7)
            }
        }
    }
}

// MARK: - Pointer Cursor Overlay

private final class HopgridPointerCursorNSView: NSView {
    private var trackingAreaRef: NSTrackingArea?
    private var isPointerInside = false
    private static weak var currentHovered: HopgridPointerCursorNSView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, Self.currentHovered === self {
            Self.currentHovered = nil
            NSCursor.arrow.set()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        Self.currentHovered = self
        NSCursor.pointingHand.set()
    }

    override func mouseMoved(with event: NSEvent) {
        if isPointerInside {
            Self.currentHovered = self
            NSCursor.pointingHand.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        Self.currentHovered = self
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        if Self.currentHovered === self {
            Self.currentHovered = nil
            NSCursor.arrow.set()
        }
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func layout() {
        super.layout()
        window?.invalidateCursorRects(for: self)
    }
}

struct HopgridPointerCursorOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        HopgridPointerCursorNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

// MARK: - Material Wave Ripple Feedback

struct HopgridMaterialWaveTapModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isDark: Bool
    let actionDelay: TimeInterval
    let action: () -> Void

    @State private var wavePoint: CGPoint = .zero
    @State private var waveScale: CGFloat = 0.04
    @State private var waveOpacity: Double = 0
    @State private var waveID: Int = 0

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geo in
                    let maxDim = max(geo.size.width, geo.size.height) * 2.2
                    Circle()
                        .fill(isDark ? Color.white : Color.accentColor)
                        .frame(width: maxDim, height: maxDim)
                        .scaleEffect(waveScale)
                        .opacity(waveOpacity)
                        .position(wavePoint)
                        .id(waveID)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .gesture(
                SpatialTapGesture(coordinateSpace: .local)
                    .onEnded { value in
                        waveID += 1
                        wavePoint = value.location
                        waveScale = 0.04
                        waveOpacity = isDark ? 0.28 : 0.22
                        withAnimation(.easeOut(duration: 0.36)) {
                            waveScale = 1.0
                            waveOpacity = 0.0
                        }
                        if actionDelay > 0 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + actionDelay) {
                                action()
                            }
                        } else {
                            action()
                        }
                    }
            )
    }
}

// MARK: - Shared Keycap & Hint Chips

public struct HopgridHairline: View {
    public init(axis: Axis = .horizontal, inset: CGFloat = 0, opacity: Double? = nil) {
        self.axis = axis
        self.inset = inset
        self.opacity = opacity
    }

    var axis: Axis = .horizontal
    var inset: CGFloat = 0
    var opacity: Double? = nil
    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        let resolvedOpacity = opacity ?? (colorScheme == .dark ? 0.09 : 0.065)
        if axis == .horizontal {
            Rectangle()
                .fill(Color.primary.opacity(resolvedOpacity))
                .frame(height: 0.5)
                .padding(.horizontal, inset)
        } else {
            Rectangle()
                .fill(Color.primary.opacity(resolvedOpacity))
                .frame(width: 0.5)
                .padding(.vertical, inset)
        }
    }
}

public struct HopgridKeycap: View {
    public init(text: String, isDark: Bool) {
        self.text = text
        self.isDark = isDark
    }

    let text: String
    let isDark: Bool

    public var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(isDark ? 0.11 : 0.065))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.10), lineWidth: 0.7)
            )
    }
}

struct HopgridHintChips: View {
    let keys: [String]
    let label: String
    let isDark: Bool

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 3) {
                ForEach(keys, id: \.self) { key in
                    HopgridKeycap(text: key, isDark: isDark)
                }
            }
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

public struct HopgridPlainPointerButtonStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .pointerCursor()
    }
}

public extension ButtonStyle where Self == HopgridPlainPointerButtonStyle {
    static var pointerPlain: HopgridPlainPointerButtonStyle { HopgridPlainPointerButtonStyle() }
}

public extension View {
    func hopgridGlassSurface(style: WindowStyle, intensity: Double, isDark: Bool, cornerRadius: CGFloat? = nil) -> some View {
        self.modifier(HopgridGlassSurfaceModifier(style: style, intensity: intensity, isDark: isDark, customCornerRadius: cornerRadius))
    }

    func pointerCursor() -> some View {
        self.overlay(HopgridPointerCursorOverlay().allowsHitTesting(false))
    }

    func materialWaveTap(
        cornerRadius: CGFloat,
        isDark: Bool,
        actionDelay: TimeInterval = 0.06,
        action: @escaping () -> Void
    ) -> some View {
        self.modifier(
            HopgridMaterialWaveTapModifier(
                cornerRadius: cornerRadius,
                isDark: isDark,
                actionDelay: actionDelay,
                action: action
            )
        )
    }
}
