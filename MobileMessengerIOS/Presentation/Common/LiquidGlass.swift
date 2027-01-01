import SwiftUI
import UIKit

enum AppTheme {
    static let primary = Color(red: 0.12, green: 0.42, blue: 0.94)
    static let aqua = Color(uiColor: .systemBlue)
    static let mint = Color(red: 0.32, green: 0.78, blue: 0.58)
    static let coral = Color(red: 0.94, green: 0.38, blue: 0.48)
    static let amber = Color(red: 0.94, green: 0.61, blue: 0.24)

    // Keep the original accent for filled controls and outgoing messages.
    static let primaryUIColor = UIColor(red: 0.12, green: 0.42, blue: 0.94, alpha: 1)

    // These are foreground inks, not fills: the light variants remain readable
    // on white/grouped surfaces, and the dark variants remain readable on steel.
    static let infoInk = adaptiveInk(light: 0x205AA5, dark: 0x94C6FF)
    static let successInk = adaptiveInk(light: 0x23734B, dark: 0x87D5AE)
    static let warningInk = adaptiveInk(light: 0x88521B, dark: 0xEDB584)
    static let dangerInk = adaptiveInk(light: 0xA52E45, dark: 0xFFA8AF)
    static let neutralInk = Color(uiColor: .secondaryLabel)

    private static func adaptiveInk(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

// Keep the existing component interfaces while using opaque system surfaces.
struct LiquidGlassBackground: View {
    var accent: Color = AppTheme.primary
    var secondaryAccent: Color = AppTheme.aqua
    var tertiaryAccent: Color = AppTheme.coral

    var body: some View {
        Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
    }
}

struct LiquidGlassRoundedSurface: View {
    let cornerRadius: CGFloat
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var innerDarkness: Double = 0

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .strokeBorderOverlay(cornerRadius: cornerRadius)
    }
}

private extension View {
    func strokeBorderOverlay(cornerRadius: CGFloat) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
        }
    }
}

struct LiquidGlassCapsuleSurface: View {
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var innerDarkness: Double = 0

    var body: some View {
        Capsule().fill(Color(uiColor: .tertiarySystemFill))
    }
}

struct LiquidGlassCircleSurface: View {
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var innerDarkness: Double = 0

    var body: some View {
        Circle().fill(innerDarkness > 0.4 ? tint : Color(uiColor: .secondarySystemGroupedBackground))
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
        cornerRadius: CGFloat = 28,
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
            .foregroundStyle(isEnabled ? Color.white : Color.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: max(44, height))
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isEnabled ? tint : Color(uiColor: .tertiarySystemFill))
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
                        .strokeBorder(Color(uiColor: .label), lineWidth: 1)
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
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: max(44, height))
            .frame(maxWidth: .infinity)
            .background(
                Color(uiColor: configuration.isPressed ? .secondarySystemFill : .tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color(uiColor: contrast == .increased ? .label : .separator),
                        lineWidth: contrast == .increased ? 1.5 : 0.5
                    )
            }
    }
}
