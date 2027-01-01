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
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

                Text(contact.phone)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            }

            Spacer()

            if isOpening {
                ProgressView()
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "message")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.infoInk)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.infoInk.opacity(0.11), in: Circle())
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOpening ? Text("Открывается") : Text(""))
    }

    private var avatar: some View {
        Circle()
            .fill(Color(uiColor: .tertiarySystemFill))
            .frame(width: 46, height: 46)
            .overlay {
                Text(initials)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.secondary)
            }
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
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 8) {
                SkeletonView(isActive: true)
                    .frame(height: 16)
                SkeletonView(isActive: true)
                    .frame(height: 12)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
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
        .padding()
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .liquidGlassCard(
            cornerRadius: 16,
            tint: tint,
            secondaryTint: .white,
            innerDarkness: 0.12
        )
    }
}
