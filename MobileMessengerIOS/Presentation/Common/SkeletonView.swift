import SwiftUI

struct SkeletonView: View {
    let isActive: Bool

    var body: some View {
        Rectangle()
            .fill(Color(uiColor: .tertiarySystemFill))
            .opacity(isActive ? 1 : 0)
            .accessibilityHidden(true)
    }
}
