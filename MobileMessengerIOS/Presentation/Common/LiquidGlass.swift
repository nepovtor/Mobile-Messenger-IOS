import SwiftUI
import UIKit

/// Shared Slate & Ember palette. Surfaces, text, controls and message fills are
/// intentionally independent; changing an accent cannot recolor message contents.
enum AppTheme {
    static let backgroundUIColor = adaptiveUIColor(light: 0xF5F4F1, dark: 0x11151A)
    static let sidebarUIColor = adaptiveUIColor(light: 0xFAF9F7, dark: 0x171C22)
    static let surfaceUIColor = adaptiveUIColor(light: 0xFFFFFF, dark: 0x20272F)
    static let raisedUIColor = adaptiveUIColor(light: 0xE8ECEF, dark: 0x26313C)
    static let borderUIColor = adaptiveUIColor(light: 0xA8B0B8, dark: 0x465463)
    static let controlBorderUIColor = adaptiveUIColor(light: 0x77848E, dark: 0x687887,
                                                       highContrastLight: 0x465463, highContrastDark: 0xAAB5C0)
    static let textUIColor = adaptiveUIColor(light: 0x182027, dark: 0xF1F3F4)
    static let mutedUIColor = adaptiveUIColor(light: 0x52616E, dark: 0xAAB5C0,
                                               highContrastLight: 0x34434F, highContrastDark: 0xE1E6EA)
    static let primaryUIColor = adaptiveUIColor(light: 0x985425, dark: 0xE0A16D)

    static let background = Color(uiColor: backgroundUIColor)
    static let sidebar = Color(uiColor: sidebarUIColor)
    static let surface = Color(uiColor: surfaceUIColor)
    static let raised = Color(uiColor: raisedUIColor)
    static let border = Color(uiColor: borderUIColor)
    static let control = adaptive(light: 0xFFFFFF, dark: 0x141B22)
    static let controlBorder = Color(uiColor: controlBorderUIColor)
    static let text = Color(uiColor: textUIColor)
    static let muted = Color(uiColor: mutedUIColor)
    static let primary = Color(uiColor: primaryUIColor)
    static let onAction = adaptive(light: 0xFFFFFF, dark: 0x1C140E)
    static let selected = adaptive(light: 0xE6EDF1, dark: 0x293A48)
    static let incoming = surface
    static let outgoing = adaptive(light: 0xDAEAF2, dark: 0x2A485C)
    static let messageMetadata = adaptive(light: 0x455662, dark: 0xD3DEE8)

    static let infoInk = adaptive(light: 0x235C92, dark: 0x9DC9F0)
    static let successInk = adaptive(light: 0x256747, dark: 0x8AD4AC)
    static let warningInk = adaptive(light: 0x80501E, dark: 0xF1BD88)
    static let dangerInk = adaptive(light: 0xA52E45, dark: 0xFFA4AF)
    static let neutralInk = muted

    // Compatibility names retained for existing call sites.
    static let aqua = primary
    static let mint = successInk
    static let coral = dangerInk
    static let amber = warningInk

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: adaptiveUIColor(light: light, dark: dark))
    }

    private static func adaptiveUIColor(
        light: UInt32, dark: UInt32,
        highContrastLight: UInt32? = nil, highContrastDark: UInt32? = nil
    ) -> UIColor {
        UIColor { traits in
            let highContrast = traits.accessibilityContrast == .high
            let hex = traits.userInterfaceStyle == .dark
                ? (highContrast ? highContrastDark ?? dark : dark)
                : (highContrast ? highContrastLight ?? light : light)
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

/// Neutral identity mark used for individual and group conversations.
struct BackforthAvatar: View {
    let initials: String
    var isGroup = false
    var size: CGFloat = 46

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            .fill(AppTheme.raised)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                    .strokeBorder(AppTheme.border, lineWidth: 0.5)
            }
            .overlay {
                if isGroup {
                    Image(systemName: "person.2")
                        .font(.system(size: size * 0.34, weight: .semibold))
                } else {
                    Text(initials)
                        .font(.system(size: size * 0.35, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
            }
            .foregroundStyle(AppTheme.text)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// Keep the existing component interfaces while using opaque system surfaces.
struct LiquidGlassBackground: View {
    var accent: Color = AppTheme.primary
    var secondaryAccent: Color = AppTheme.aqua
    var tertiaryAccent: Color = AppTheme.coral

    var body: some View {
        AppTheme.background.ignoresSafeArea()
    }
}

struct LiquidGlassRoundedSurface: View {
    let cornerRadius: CGFloat
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var innerDarkness: Double = 0

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(AppTheme.surface)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(innerDarkness >= 0.10 ? AppTheme.controlBorder : AppTheme.border,
                                  lineWidth: innerDarkness >= 0.10 ? 1 : 0.5)
            }
    }
}

struct LiquidGlassCapsuleSurface: View {
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var innerDarkness: Double = 0

    var body: some View {
        Capsule().fill(AppTheme.raised)
    }
}

struct LiquidGlassCircleSurface: View {
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var innerDarkness: Double = 0

    var body: some View {
        Circle()
            .fill(innerDarkness > 0.4 ? tint : AppTheme.control)
            .overlay {
                if innerDarkness <= 0.4 {
                    Circle().strokeBorder(AppTheme.controlBorder, lineWidth: 1)
                }
            }
    }
}

private struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color
    let secondaryTint: Color
    let innerDarkness: Double

    func body(content: Content) -> some View {
        content.background(
            LiquidGlassRoundedSurface(
                cornerRadius: cornerRadius,
                tint: tint,
                secondaryTint: secondaryTint,
                innerDarkness: innerDarkness
            )
        )
    }
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    let tint: Color
    let secondaryTint: Color
    let innerDarkness: Double

    func body(content: Content) -> some View {
        content.background(
            LiquidGlassCapsuleSurface(
                tint: tint,
                secondaryTint: secondaryTint,
                innerDarkness: innerDarkness
            )
        )
    }
}

private struct LiquidGlassCircleModifier: ViewModifier {
    let tint: Color
    let secondaryTint: Color
    let innerDarkness: Double

    func body(content: Content) -> some View {
        content.background(
            LiquidGlassCircleSurface(
                tint: tint,
                secondaryTint: secondaryTint,
                innerDarkness: innerDarkness
            )
        )
    }
}

extension View {
    func liquidGlassCard(
        cornerRadius: CGFloat = 14,
        tint: Color = AppTheme.primary,
        secondaryTint: Color = AppTheme.aqua,
        innerDarkness: Double = 0
    ) -> some View {
        modifier(
            LiquidGlassCardModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                secondaryTint: secondaryTint,
                innerDarkness: innerDarkness
            )
        )
    }

    func liquidGlassCapsule(
        tint: Color = AppTheme.primary,
        secondaryTint: Color = AppTheme.aqua,
        innerDarkness: Double = 0
    ) -> some View {
        modifier(
            LiquidGlassCapsuleModifier(
                tint: tint,
                secondaryTint: secondaryTint,
                innerDarkness: innerDarkness
            )
        )
    }

    func liquidGlassCircle(
        tint: Color = AppTheme.primary,
        secondaryTint: Color = AppTheme.aqua,
        innerDarkness: Double = 0
    ) -> some View {
        modifier(
            LiquidGlassCircleModifier(
                tint: tint,
                secondaryTint: secondaryTint,
                innerDarkness: innerDarkness
            )
        )
    }
}

struct LiquidGlassProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? AppTheme.onAction : AppTheme.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: max(44, height))
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isEnabled ? tint : AppTheme.raised)
                    .overlay {
                        // Darken the filled control when pressed rather than
                        // washing it out against a light background.
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.black.opacity(isEnabled && configuration.isPressed ? 0.16 : 0))
                    }
            }
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AppTheme.text, lineWidth: 1)
                }
            }
    }
}

struct LiquidGlassSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    var tint: Color = .white
    var secondaryTint: Color = AppTheme.aqua
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? AppTheme.text : AppTheme.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: max(44, height))
            .frame(maxWidth: .infinity)
            .background(
                configuration.isPressed ? AppTheme.selected : AppTheme.control,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        contrast == .increased ? AppTheme.text : AppTheme.controlBorder,
                        lineWidth: contrast == .increased ? 1.5 : 1
                    )
            }
    }
}
