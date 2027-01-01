import SwiftUI

struct ProfileSectionCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer

    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .liquidGlassCard(
                cornerRadius: 26,
                tint: isHighContrastDarkActive ? .blue : AppTheme.primary,
                secondaryTint: isHighContrastDarkActive ? .cyan : AppTheme.aqua,
                innerDarkness: isHighContrastDarkActive ? 0.12 : 0.02
            )
        }
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

struct ProfileInfoRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let systemImage: String
    let title: String
    let value: String

    var detail: String?
    var tint: Color = .blue
    var monospaced = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.14))
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Group {
                    if monospaced {
                        Text(value)
                            .font(.system(.footnote, design: .monospaced))
                    } else {
                        Text(value)
                            .font(.body.weight(.semibold))
                    }
                }
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : (monospaced ? 3 : 2))
                .multilineTextAlignment(.leading)

                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }
}

struct ProfileStatusBadge: View {
    enum Tone {
        case neutral
        case success
        case warning
        case danger

        var tint: Color {
            switch self {
            case .neutral:
                return AppTheme.infoInk
            case .success:
                return AppTheme.successInk
            case .warning:
                return AppTheme.warningInk
            case .danger:
                return AppTheme.dangerInk
            }
        }
    }

    let title: String
    let tone: Tone

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tone.tint)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tone.tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlassCapsule(
            tint: tone.tint,
            secondaryTint: .white,
            innerDarkness: 0.12
        )
    }
}
