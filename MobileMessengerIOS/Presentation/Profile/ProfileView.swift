import SwiftUI

struct ProfileView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmsLogout = false
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var notificationManager = PushNotificationManager.shared
    @StateObject private var viewModel: ProfileViewModel

    @MainActor
    init(container: AppContainer) {
        _viewModel = StateObject(wrappedValue: container.makeProfileViewModel())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerCard
                    accountSection
                    appearanceSection
                    preferencesSection
                    notificationsSection
                    if container.showTechnicalDetailsInProfile {
                        realtimeSection
                        securitySection
                    }
                    actionsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(backgroundView)
            .navigationTitle("Профиль")
            .navigationBarTitleDisplayMode(.large)
            .confirmationDialog("Выйти из аккаунта?", isPresented: $confirmsLogout, titleVisibility: .visible) {
                Button("Выйти", role: .destructive) { viewModel.logout() }
                Button("Отмена", role: .cancel) { }
            } message: {
                Text("Текущая сессия будет завершена.")
            }
            .refreshable {
                syncViewModel()
                await viewModel.refreshProfile()
            }
            .task(id: taskKey) {
                syncViewModel()
                await viewModel.loadProfileIfNeeded()
            }
            .onChange(of: sessionStore.state) { _, _ in
                syncViewModel()
            }
            .onChange(of: container.realtimeConnectionState) { _, _ in
                syncViewModel()
            }
            .onChange(of: container.configurationRevision) { _, _ in
                syncViewModel()
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    BackforthAvatar(initials: viewModel.initials, size: 64)
                    profileIdentity
                }
            } else {
                HStack(alignment: .center, spacing: 16) {
                    BackforthAvatar(initials: viewModel.initials, size: 72)
                    profileIdentity
                }
            }

            Divider().overlay(AppTheme.border)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { profileBadges }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { profileBadges }
                    VStack(alignment: .leading, spacing: 8) { profileBadges }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 16, innerDarkness: isHighContrastDarkActive ? 0.12 : 0.04)
    }

    private var profileIdentity: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProfileStatusBadge(
                title: viewModel.accountBadgeTitle,
                tone: viewModel.accountBadgeTitle == "Демо-аккаунт" ? .warning : .neutral
            )
            Text(viewModel.displayName)
                .font(.title2.weight(.bold))
                .foregroundStyle(AppTheme.text)
                .accessibilityAddTraits(.isHeader)
            if container.showPhoneNumberInProfile {
                Text(viewModel.phone)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            if container.showTechnicalDetailsInProfile,
               let userIDFootnote = viewModel.userIDFootnote {
                Text("\(userIDFootnote): \(viewModel.userIDText)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var profileBadges: some View {
        ProfileStatusBadge(title: viewModel.realtimeStatus.title, tone: realtimeBadgeTone)
        ProfileStatusBadge(title: viewModel.environmentInfo.badgeTitle, tone: .neutral)
    }

    private var accountSection: some View {
        ProfileSectionCard(title: "Аккаунт") {
            if container.showPhoneNumberInProfile {
                ProfileInfoRow(
                    systemImage: "phone.fill",
                    title: "Телефон",
                    value: viewModel.phone,
                    detail: "Контакт из профиля текущего аккаунта.",
                    tint: AppTheme.muted
                )

                divider
            }

            VStack(alignment: .leading, spacing: 14) {
                ProfileInfoRow(
                    systemImage: "person.text.rectangle.fill",
                    title: "Имя в приложении",
                    value: viewModel.displayName,
                    detail: viewModel.accountBadgeDetail,
                    tint: AppTheme.muted
                )

                if viewModel.isEditingDisplayName {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Новое имя", text: $viewModel.editedDisplayName)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                LiquidGlassRoundedSurface(
                                    cornerRadius: 16,
                                    tint: .white,
                                    secondaryTint: AppTheme.aqua,
                                    innerDarkness: isHighContrastDarkActive ? 0.18 : 0.10
                                )
                            )

                        if let message = viewModel.inlineMessage {
                            Text(message)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(viewModel.didSaveDisplayName ? AppTheme.successInk : AppTheme.dangerInk)
                        }

                        HStack(spacing: 12) {
                            Button("Отмена") {
                                viewModel.cancelEditingDisplayName()
                            }
                            .buttonStyle(
                                LiquidGlassSecondaryButtonStyle(
                                    tint: .white,
                                    secondaryTint: AppTheme.aqua
                                )
                            )

                            Button {
                                Task {
                                    await viewModel.saveDisplayName()
                                }
                            } label: {
                                if viewModel.isSavingDisplayName {
                                    ProgressView()
                                        .tint(AppTheme.onAction)
                                } else {
                                    Text("Сохранить")
                                }
                            }
                            .buttonStyle(
                                LiquidGlassProminentButtonStyle(
                                    tint: AppTheme.primary,
                                    secondaryTint: AppTheme.aqua
                                )
                            )
                            .disabled(viewModel.isSavingDisplayName || !viewModel.canSaveDisplayName)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                } else {
                    HStack {
                        Button("Изменить имя") {
                            viewModel.startEditingDisplayName()
                        }
                        .buttonStyle(
                            LiquidGlassProminentButtonStyle(
                                tint: AppTheme.primary,
                                secondaryTint: AppTheme.aqua
                            )
                        )
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                }
            }

            if container.showTechnicalDetailsInProfile {
                divider

                ProfileInfoRow(
                    systemImage: "number.square.fill",
                    title: "ID пользователя",
                    value: viewModel.userIDText,
                    detail: "Используется для привязки чатов и сессии к аккаунту.",
                    tint: AppTheme.muted,
                    monospaced: true
                )

                divider

                ProfileInfoRow(
                    systemImage: "server.rack",
                    title: viewModel.environmentInfo.title,
                    value: viewModel.environmentInfo.badgeTitle,
                    detail: viewModel.environmentInfo.detail,
                    tint: AppTheme.muted
                )
            }
        }
    }

    private var realtimeSection: some View {
        ProfileSectionCard(title: "Соединение") {
            ProfileInfoRow(
                systemImage: realtimeSystemImage,
                title: "Статус соединения",
                value: viewModel.realtimeStatus.title,
                detail: viewModel.realtimeStatus.detail,
                tint: realtimeAccent
            )
        }
    }

    private var securitySection: some View {
        ProfileSectionCard(title: "Безопасность") {
            ProfileInfoRow(
                systemImage: "key.fill",
                title: "Токен в Keychain",
                value: viewModel.hasStoredToken
                    ? "Защищён на этом устройстве"
                    : "Нет активного токена",
                detail: "Значение токена никогда не отображается в профиле.",
                tint: AppTheme.muted
            )

            divider

            ProfileInfoRow(
                systemImage: "shield.lefthalf.filled",
                title: "Очистка при выходе",
                value: "Чаты, сообщения, сессия и соединение очищаются",
                detail: "При выходе используется безопасная процедура очистки.",
                tint: AppTheme.dangerInk
            )
        }
    }

    private var appearanceSection: some View {
        ProfileSectionCard(title: "Оформление") {
            VStack(alignment: .leading, spacing: 16) {
                ProfileInfoRow(
                    systemImage: container.appearanceMode.systemImage,
                    title: "Тема",
                    value: container.appearanceMode.title,
                    detail: "Определяет внешний вид всего приложения.",
                    tint: AppTheme.muted
                )

                Picker("Тема", selection: appearanceBinding) {
                    ForEach(AppContainer.AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .tint(AppTheme.primary)
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
    }

    private var preferencesSection: some View {
        ProfileSectionCard(title: "Настройки") {
            settingsToggleRow(
                systemImage: "circle.lefthalf.filled",
                title: "Высокая контрастность",
                detail: "Делает карточки и текст заметнее в тёмной теме.",
                tint: AppTheme.muted,
                isOn: highContrastDarkModeBinding
            )

            divider

            settingsToggleRow(
                systemImage: "phone.circle.fill",
                title: "Показывать телефон",
                detail: "Отображает номер в шапке и сведениях об аккаунте.",
                tint: AppTheme.muted,
                isOn: showPhoneNumberBinding
            )

            divider

            settingsToggleRow(
                systemImage: "gearshape.2.fill",
                title: "Технические сведения",
                detail: "Показывает соединение, безопасность, среду и ID пользователя.",
                tint: AppTheme.muted,
                isOn: showTechnicalDetailsBinding
            )
        }
    }

    private var notificationsSection: some View {
        ProfileSectionCard(title: "Push-уведомления") {
            ProfileInfoRow(
                systemImage: "bell.badge.fill",
                title: "Удалённые уведомления",
                value: notificationManager.statusTitle,
                detail: notificationManager.statusDetail,
                tint: notificationAccent
            )

            if container.showTechnicalDetailsInProfile,
               let tokenPreview = notificationManager.deviceTokenPreview {
                divider

                ProfileInfoRow(
                    systemImage: "number.square.fill",
                    title: "Токен APNs",
                    value: tokenPreview,
                    detail: "Последний токен устройства, полученный на этом iPhone.",
                    tint: AppTheme.muted,
                    monospaced: true
                )
            }

            divider

            VStack(spacing: 10) {
                if notificationManager.canRequestAuthorization {
                    Button {
                        Task {
                            await notificationManager.requestAuthorizationAndRegister()
                        }
                    } label: {
                        Text("Включить push")
                    }
                    .buttonStyle(
                        LiquidGlassProminentButtonStyle(
                            tint: AppTheme.primary,
                            secondaryTint: AppTheme.aqua
                        )
                    )
                }

                if notificationManager.canRefreshRegistration {
                    Button {
                        Task {
                            await notificationManager.syncAuthorizedStateForCurrentSession()
                        }
                    } label: {
                        Text("Обновить регистрацию")
                    }
                    .buttonStyle(
                        LiquidGlassSecondaryButtonStyle(
                            tint: .white,
                            secondaryTint: AppTheme.aqua
                        )
                    )
                }

                if notificationManager.canOpenSettings {
                    Button("Открыть настройки") {
                        notificationManager.openApplicationSettings()
                    }
                    .buttonStyle(
                        LiquidGlassSecondaryButtonStyle(
                            tint: .white,
                            secondaryTint: AppTheme.coral
                        )
                    )
                }

            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private var actionsSection: some View {
        ProfileSectionCard(title: "Действия") {
            if !viewModel.isEditingDisplayName,
               let message = viewModel.inlineMessage {
                HStack {
                    Text(message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(viewModel.didSaveDisplayName ? AppTheme.successInk : AppTheme.dangerInk)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)

                divider
            }

            Button {
                Task {
                    syncViewModel()
                    await viewModel.refreshProfile()
                }
            } label: {
                actionRow(
                    systemImage: "arrow.clockwise",
                    title: "Обновить профиль",
                    detail: "Загрузить актуальные контактные данные и статус.",
                    tint: AppTheme.muted
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoadingProfile)

            divider

            Button(role: .destructive) {
                confirmsLogout = true
            } label: {
                actionRow(
                    systemImage: "rectangle.portrait.and.arrow.right",
                    title: "Выйти из аккаунта",
                    detail: "Безопасно завершить текущую сессию.",
                    tint: AppTheme.dangerInk,
                    isDestructive: true
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var appearanceBinding: Binding<AppContainer.AppearanceMode> {
        Binding(
            get: { container.appearanceMode },
            set: { container.updateAppearanceMode($0) }
        )
    }

    private var highContrastDarkModeBinding: Binding<Bool> {
        Binding(
            get: { container.highContrastDarkMode },
            set: { container.updateHighContrastDarkMode($0) }
        )
    }

    private var showPhoneNumberBinding: Binding<Bool> {
        Binding(
            get: { container.showPhoneNumberInProfile },
            set: { container.updateShowPhoneNumberInProfile($0) }
        )
    }

    private var showTechnicalDetailsBinding: Binding<Bool> {
        Binding(
            get: { container.showTechnicalDetailsInProfile },
            set: { container.updateShowTechnicalDetailsInProfile($0) }
        )
    }

    private var realtimeBadgeTone: ProfileStatusBadge.Tone {
        switch viewModel.realtimeStatus {
        case .connected:
            return .success
        case .connecting:
            return .neutral
        case .reconnecting:
            return .warning
        case .disconnected, .failed:
            return .danger
        }
    }

    private var realtimeAccent: Color {
        switch viewModel.realtimeStatus {
        case .connected:
            return AppTheme.successInk
        case .connecting:
            return AppTheme.infoInk
        case .reconnecting:
            return AppTheme.warningInk
        case .disconnected, .failed:
            return AppTheme.dangerInk
        }
    }

    private var notificationAccent: Color {
        switch notificationManager.authorizationState {
        case .authorized:
            switch notificationManager.syncState {
            case .synced:
                return AppTheme.successInk
            case .registering:
                return AppTheme.infoInk
            case .failed:
                return AppTheme.dangerInk
            case .idle:
                return AppTheme.warningInk
            }
        case .denied:
            return AppTheme.dangerInk
        case .notDetermined, .unknown:
            return AppTheme.warningInk
        }
    }

    private var realtimeSystemImage: String {
        switch viewModel.realtimeStatus {
        case .connected:
            return "checkmark.circle.fill"
        case .connecting:
            return "antenna.radiowaves.left.and.right"
        case .reconnecting:
            return "arrow.triangle.2.circlepath"
        case .disconnected:
            return "wifi.slash"
        case .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    private var divider: some View {
        Divider()
            .overlay(AppTheme.border.opacity(0.45))
            .padding(.leading, 58)
    }

    private var taskKey: String {
        let authPart = sessionStore.currentUserID?.uuidString ?? "logged-out"
        let realtimePart = String(describing: container.realtimeConnectionState)
        return "\(authPart)-\(container.configurationRevision)-\(realtimePart)"
    }

    private var backgroundView: some View {
        LiquidGlassBackground(
            accent: AppTheme.primary,
            secondaryAccent: AppTheme.aqua,
            tertiaryAccent: AppTheme.coral
        )
    }

    private func actionRow(
        systemImage: String,
        title: String,
        detail: String,
        tint: Color,
        isDestructive: Bool = false
    ) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.raised)
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isDestructive ? AppTheme.dangerInk : AppTheme.text)

                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }

            Spacer()

            if systemImage == "arrow.clockwise", viewModel.isLoadingProfile {
                ProgressView()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }

    private func settingsToggleRow(
        systemImage: String,
        title: String,
        detail: String,
        tint: Color,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(alignment: .top, spacing: 12) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 40, height: 40)
                        .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.text)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(AppTheme.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }

    private func syncViewModel() {
        viewModel.update(
            sessionState: sessionStore.state,
            realtimeState: container.realtimeConnectionState,
            environment: container.profileEnvironmentInfo
        )
    }
}
