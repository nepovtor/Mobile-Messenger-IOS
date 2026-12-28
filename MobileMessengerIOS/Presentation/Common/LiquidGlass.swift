import SwiftUI
import UIKit

enum AppTheme {
    static let primary = Color(red: 0.12, green: 0.42, blue: 0.94)
    static let aqua = Color(uiColor: .systemBlue)
    static let mint = Color(red: 0.32, green: 0.78, blue: 0.58)
    static let coral = Color(red: 0.94, green: 0.38, blue: 0.48)
    static let amber = Color(red: 0.94, green: 0.61, blue: 0.24)

    static let primaryUIColor = UIColor(red: 0.12, green: 0.42, blue: 0.94, alpha: 1)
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
    var tint: Color = AppTheme.primary
    var secondaryTint: Color = AppTheme.aqua
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.white : Color.secondary)
            .padding(.horizontal, 16)
            .frame(minHeight: height)
            .frame(maxWidth: .infinity)
            .background(
                isEnabled ? tint.opacity(configuration.isPressed ? 0.8 : 1) : Color(uiColor: .tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
    }
}

struct LiquidGlassSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var tint: Color = .white
    var secondaryTint: Color = AppTheme.aqua
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 16)
            .frame(minHeight: height)
            .frame(maxWidth: .infinity)
            .background(
                Color(uiColor: configuration.isPressed ? .secondarySystemFill : .tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
    }
}
