import SwiftUI

struct MapPrivacyCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Приватность", systemImage: "lock.shield.fill")
                .font(.headline)
                .foregroundStyle(AppTheme.infoInk)

            Text("Геолокация доступна только вашим контактам, пока передача включена.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.text)

            Text("Фоновое отслеживание выключено. Сохраняется только последняя точка.")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(
            cornerRadius: 14,
            tint: AppTheme.primary,
            secondaryTint: AppTheme.aqua,
            innerDarkness: 0.18
        )
    }
}

struct MapMarkerBadge: View {
    let title: String
    let isCurrentUser: Bool
    let isOutdated: Bool

    var body: some View {
        VStack(spacing: 3) {
            if isCurrentUser {
                Text("Вы")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.onAction)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.primary, in: RoundedRectangle(cornerRadius: 14))
            } else {
                BackforthAvatar(initials: ProfileViewModel.makeInitials(from: title), size: 44)
            }

            if isOutdated {
                Label("Устарело", systemImage: "clock")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .foregroundStyle(AppTheme.warningInk)
                    .background(AppTheme.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(AppTheme.border, lineWidth: 1) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOutdated ? "\(title), геолокация устарела" : title)
    }
}

struct MapLocationDetailCard: View {
    let marker: MapMarkerItem
    let isOpeningChat: Bool
    let onDismiss: () -> Void
    let onOpenChat: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(marker.title)
                        .font(.headline)
                    Text(marker.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть сведения о местоположении")
            }

            if marker.isOutdated {
                Label("Геолокация устарела", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.warningInk)
            }

            if let updatedAt = marker.updatedAt {
                Label(MapView.formattedTimestamp(updatedAt), systemImage: "clock")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }

            if let accuracy = marker.accuracy {
                Label("Точность ~\(Int(accuracy)) м", systemImage: "scope")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }

            if !marker.isCurrentUser {
                Button(action: onOpenChat) {
                    HStack {
                        if isOpeningChat {
                            ProgressView()
                                .tint(AppTheme.onAction)
                        }
                        Text(isOpeningChat ? "Открываем…" : "Открыть чат")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(
                    LiquidGlassProminentButtonStyle(
                        tint: AppTheme.primary,
                        secondaryTint: AppTheme.aqua
                    )
                )
                .disabled(isOpeningChat)
            }
        }
        .padding(18)
        .liquidGlassCard(
            cornerRadius: 16,
            tint: AppTheme.coral,
            secondaryTint: AppTheme.aqua,
            innerDarkness: 0.18
        )
    }
}
