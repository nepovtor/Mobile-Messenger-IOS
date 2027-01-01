import SwiftUI

struct MessageStatusView: View {
    let status: MessageStatus

    var body: some View {
        Image(systemName: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(ink)
            .accessibilityLabel(Text(accessibilityName))
    }

    private var systemImage: String {
        switch status {
        case .sending: "paperplane"
        case .sent: "checkmark"
        case .delivered: "checkmark.circle"
        case .read: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var ink: Color {
        switch status {
        case .sending, .sent: AppTheme.neutralInk
        case .delivered: AppTheme.infoInk
        case .read: AppTheme.successInk
        case .failed: AppTheme.dangerInk
        }
    }

    private var accessibilityName: LocalizedStringKey {
        switch status {
        case .sending: "Отправляется"
        case .sent: "Отправлено"
        case .delivered: "Доставлено"
        case .read: "Прочитано"
        case .failed: "Не отправлено"
        }
    }
}
