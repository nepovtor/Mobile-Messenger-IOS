import SwiftUI

struct ContactRow: View, Equatable {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let contact: Contact
    let isOpening: Bool

    static func == (lhs: ContactRow, rhs: ContactRow) -> Bool {
        lhs.contact == rhs.contact && lhs.isOpening == rhs.isOpening
    }

    var body: some View {
        HStack(spacing: 14) {
            avatar
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(contact.displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

                Text(contact.phone)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            }

            Spacer()

            if isOpening {
                ProgressView()
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "message")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.primary)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.control, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.controlBorder) }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOpening ? Text("Открывается") : Text(""))
    }

    private var avatar: some View {
        BackforthAvatar(initials: initials, size: 46)
    }

    private var initials: String {
        ProfileViewModel.makeInitials(from: contact.displayName)
    }
}

struct ContactRowSkeleton: View {
    var body: some View {
        HStack(spacing: 14) {
            SkeletonView(isActive: true)
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 8) {
                SkeletonView(isActive: true)
                    .frame(height: 16)
                SkeletonView(isActive: true)
                    .frame(height: 12)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.surface)
        )
        .accessibilityHidden(true)
    }
}

struct BannerMessageView: View {
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote.weight(.medium))
            Spacer()
        }
        .padding(12)
        .foregroundStyle(AppTheme.text)
        .accessibilityElement(children: .combine)
        .liquidGlassCard(
            cornerRadius: 16,
            tint: tint,
            secondaryTint: .white,
            innerDarkness: 0.12
        )
    }
}
