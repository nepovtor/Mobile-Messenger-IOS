import SwiftUI
import Combine

struct AuthView: View {
    @StateObject private var viewModel: AuthViewModel
    @ObservedObject private var container: AppContainer
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var focusedField: AuthField?
    @State private var isDemoAccountsExpanded = false
    @State private var isBackendSupportExpanded = false
    let onAuthorized: () -> Void

    private enum AuthField: Hashable {
        case contact
        case code
    }

    private enum ScrollTarget: Hashable {
        case top
        case flow
        case bottom
    }

    @MainActor
    init(onAuthorized: @escaping () -> Void) {
        self.init(container: .shared, onAuthorized: onAuthorized)
    }

    @MainActor
    init(container: AppContainer, onAuthorized: @escaping () -> Void) {
        _container = ObservedObject(wrappedValue: container)
        _viewModel = StateObject(wrappedValue: container.makeAuthViewModel())
        self.onAuthorized = onAuthorized
    }

    var body: some View {
        ZStack {
            AuthenticationBackdrop()

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 24) {
                        heroSection
                            .id(ScrollTarget.top)
                        authCard
                        Color.clear
                            .frame(height: 1)
                            .id(ScrollTarget.bottom)
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 36)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: viewModel.telegramPairingExpiresIn) { _, expiresIn in
                    guard expiresIn != nil else { return }
                    scrollAfterLayout(to: .flow, using: proxy)
                }
                .onChange(of: viewModel.isCodeSent) { _, isCodeSent in
                    guard isCodeSent else { return }
                    focusedField = .code
                    scrollAfterLayout(to: .flow, using: proxy, delay: .milliseconds(350))
                }
                .onChange(of: isDemoAccountsExpanded) { _, isExpanded in
                    guard isExpanded else { return }
                    scrollAfterLayout(to: .bottom, using: proxy)
                }
                .onChange(of: isBackendSupportExpanded) { _, isExpanded in
                    guard isExpanded else { return }
                    scrollAfterLayout(to: .bottom, using: proxy)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.screenMode)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.credentialMode)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.isCodeSent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.telegramPairingExpiresIn)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") {
                    focusedField = nil
                }
            }
        }
        .onReceive(viewModel.sessionStore.$state) { state in
            if case .authenticated = state {
                onAuthorized()
            }
        }
    }

    private var heroSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(AppTheme.text)
                    .frame(width: 52, height: 52)
                    .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                Text("Backforth")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(AppTheme.text)
                    .accessibilityAddTraits(.isHeader)
            }

            Text("Вернитесь к разговору.")
                .font(.title2.weight(.semibold))
                .foregroundStyle(AppTheme.text)
            Text("Войдите по номеру телефона и одноразовому коду из Telegram.")
                .font(.body)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var currentStep: Int {
        if viewModel.isCodeSent { return 2 }
        if viewModel.telegramPairingExpiresIn != nil { return 1 }
        return 0
    }

    @ViewBuilder
    private var signInSteps: some View {
        let labels = ["Номер", "Telegram", "Код"]
        if dynamicTypeSize.isAccessibilitySize {
            Text("Шаг \(currentStep + 1) из 3: \(labels[currentStep])")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.primary)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(labels.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(index <= currentStep ? AppTheme.primary : AppTheme.raised)
                            .frame(height: 4)
                        Text(labels[index])
                            .font(.caption.weight(index == currentStep ? .semibold : .regular))
                            .foregroundStyle(index == currentStep ? AppTheme.primary : AppTheme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Шаг \(currentStep + 1) из 3: \(labels[currentStep])")
        }
    }

    private var authCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(stepHeading)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            signInSteps

            if let lastUsedLogin = viewModel.lastUsedLogin,
               lastUsedLogin.demoAccount != nil {
                quickResumeSection(lastUsedLogin)
            }

            contactField
            codeSection

            if let error = viewModel.errorMessage {
                errorCard(error)
            }

            if shouldShowBackendSupport {
                backendSupportSection
            }

            if viewModel.isDemoAuthAvailable {
                demoAccountsSection
            }
        }
        .padding(20)
        .background(AuthenticationCardSurface(cornerRadius: 16))
    }

    private var stepHeading: String {
        if viewModel.isCodeSent { return "Подтвердите вход" }
        if viewModel.telegramPairingExpiresIn != nil { return "Подтвердите номер" }
        return "Войти"
    }

    private var contactHint: String {
        if viewModel.contact.isEmpty {
            return "В международном формате, например +375291234567"
        }
        if viewModel.isContactValid {
            return ""
        }
        return "Начните номер со знака +."
    }

    private var contactHintColor: Color {
        guard !viewModel.contact.isEmpty else { return Color.secondary }
        return Color.secondary
    }

    private func errorCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(AppTheme.dangerInk)

            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.dangerInk.opacity(0.10))
        )
    }

    private func statusCard(title: String, message: String, systemImage: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(AppTheme.aqua)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AuthenticationCardSurface(cornerRadius: 18, fill: AppTheme.raised))
    }

    private var contactField: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel("Номер телефона", systemImage: "iphone")
            TextField(
                "+375 29 123-45-67",
                text: Binding(
                    get: { viewModel.contact },
                    set: viewModel.updateContact
                )
            )
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body)
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .background(fieldBackground(isFocused: focusedField == .contact))
                .accessibilityLabel("Номер телефона")
                .focused($focusedField, equals: .contact)

            if !contactHint.isEmpty {
                Text(contactHint)
                    .font(.footnote)
                    .foregroundStyle(contactHintColor)
            }
        }
    }

    private var codeSection: some View {
        Group {
            if viewModel.isCodeSent {
                verificationSection
            } else if viewModel.telegramPairingExpiresIn != nil {
                pairingConfirmationSection
            } else {
                telegramStartSection
            }
        }
        .id(ScrollTarget.flow)
    }

    private func scrollAfterLayout(
        to target: ScrollTarget,
        using proxy: ScrollViewProxy,
        delay: Duration = .milliseconds(180)
    ) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                proxy.scrollTo(target, anchor: target == .bottom ? .bottom : .center)
            }
        }
    }

    private var telegramStartSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldLabel("Код из Telegram", systemImage: "paperplane.fill")

            Text("Отправьте боту свой контакт, затем вернитесь за кодом.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            primaryButton(
                title: "Открыть Telegram",
                systemImage: "paperplane.fill",
                isLoading: viewModel.isLinkingTelegram,
                isEnabled: viewModel.isContactValid && !viewModel.isLinkingTelegram,
                action: linkTelegram
            )

            Button(action: requestCode) {
                Text("Telegram уже привязан? Получить код")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(viewModel.isContactValid ? AppTheme.aqua : Color.primary.opacity(0.38))
            .disabled(!viewModel.isContactValid || viewModel.isRequestingCode)
        }
    }

    private var pairingConfirmationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusCard(
                title: "Telegram открыт",
                message: "Отправьте боту свой контакт, затем вернитесь и запросите одноразовый код.",
                systemImage: "arrow.up.right.circle.fill"
            )

            primaryButton(
                title: "Получить код",
                systemImage: "number.circle.fill",
                isLoading: viewModel.isRequestingCode,
                isEnabled: viewModel.isContactValid && !viewModel.isRequestingCode,
                action: requestCode
            )

            Button(action: linkTelegram) {
                Text("Открыть Telegram ещё раз")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.aqua)
            .disabled(viewModel.isLinkingTelegram)

            if let seconds = viewModel.telegramPairingExpiresIn {
                Text("Защищённая ссылка активна ещё \(seconds) сек.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    private var verificationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldLabel("Код подтверждения", systemImage: "number.circle.fill")

            TextField("Код из Telegram", text: $viewModel.code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .multilineTextAlignment(.center)
                .font(.system(size: 24, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .background(fieldBackground(isFocused: focusedField == .code))
                .accessibilityLabel("Код подтверждения")
                .focused($focusedField, equals: .code)
                .onChange(of: viewModel.code) { _, value in
                    let sanitized = String(value.filter(\.isNumber).prefix(6))
                    if sanitized != value {
                        viewModel.code = sanitized
                    }
                }

            if let seconds = viewModel.codeExpirationSeconds {
                Text("Код действует ещё \(seconds) сек.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }

            primaryButton(
                title: "Войти",
                systemImage: "arrow.right.circle.fill",
                isLoading: viewModel.isVerifyingCode,
                isEnabled: viewModel.isCodeValid && !viewModel.isVerifyingCode,
                action: verify
            )

            Button(action: requestCode) {
                Text("Запросить новый код")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.aqua)
            .disabled(viewModel.isRequestingCode)
        }
    }

    private var demoAccountsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                isDemoAccountsExpanded.toggle()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.2.fill")
                    Text("Демо-аккаунты")
                        .font(.body.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isDemoAccountsExpanded ? 180 : 0))
                }
                .foregroundStyle(Color.primary.opacity(0.82))
            }
            .buttonStyle(.plain)

            if isDemoAccountsExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(viewModel.demoAccounts) { account in
                            DemoAccountCard(
                                account: account,
                                isSelected: account.contact == viewModel.contact
                            ) {
                                viewModel.selectDemoAccount(account)
                            } onQuickSignIn: {
                                Task { await viewModel.signInDemoAccount(account) }
                            }
                            .frame(width: 292)
                        }
                    }
                }

                Text("Демо-аккаунты доступны только в Debug-сборке.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    private func quickResumeSection(_ lastUsedLogin: AuthLastUsedLogin) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 28))
                .foregroundStyle(AppTheme.aqua)

            VStack(alignment: .leading, spacing: 2) {
                Text("Продолжить как \(lastUsedLogin.title)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(lastUsedLogin.subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }

            Spacer(minLength: 0)

            Button("Войти") {
                Task { await viewModel.signInLastUsedDemoAccount() }
            }
            .font(.subheadline.weight(.bold))
            .buttonStyle(LiquidGlassProminentButtonStyle(height: 44))
            .frame(maxWidth: 100)
        }
        .padding(14)
        .background(AuthenticationCardSurface(cornerRadius: 18, fill: AppTheme.raised))
    }

    private var shouldShowBackendSupport: Bool {
        container.isUsingCustomRESTBaseURL
    }

    private var backendSupportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                isBackendSupportExpanded.toggle()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                    Text("Проблемы с подключением?")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isBackendSupportExpanded ? 180 : 0))
                }
                .foregroundStyle(Color.primary.opacity(0.78))
            }
            .buttonStyle(.plain)

            if isBackendSupportExpanded {
                Text("На устройстве активен кастомный backend. Если вход или Telegram работают нестабильно, вернитесь на встроенный production backend.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                compactActionButton(
                    title: "Сбросить адрес сервера",
                    systemImage: "arrow.counterclockwise",
                    prominent: false,
                    action: resetBackendConfiguration
                )
            }
        }
        .padding(.vertical, 4)
    }

    private func fieldBackground(isFocused: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(AppTheme.control)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isFocused ? AppTheme.primary : AppTheme.controlBorder,
                                  lineWidth: isFocused ? 2 : 1)
            }
    }

    private func fieldLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
            Text(title)
                .font(.body.weight(.semibold))
        }
        .foregroundStyle(.primary)
    }

    private func primaryButton(
        title: String,
        systemImage: String,
        isLoading: Bool,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if isLoading {
                    ProgressView()
                        .tint(AppTheme.onAction)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 20, weight: .semibold))
                }

                Text(title)
                    .font(.body.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .frame(minHeight: 50)
        }
        .buttonStyle(
            LiquidGlassProminentButtonStyle(
                tint: AppTheme.primary,
                secondaryTint: AppTheme.coral,
                height: 50
            )
        )
        .disabled(!isEnabled)
    }

    private func compactActionButton(
        title: String,
        systemImage: String,
        prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))

                Text(title)
                    .font(.body.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .frame(minHeight: 54)
        }
        .modifier(
            CompactActionButtonStyleModifier(prominent: prominent)
        )
    }

    private func segment<Value: Hashable>(
        items: [Value],
        selected: Value,
        title: KeyPath<Value, String>,
        action: @escaping (Value) -> Void
    ) -> some View {
        HStack(spacing: 10) {
            ForEach(items, id: \.self) { item in
                Button {
                    action(item)
                } label: {
                    Text(item[keyPath: title])
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(item == selected ? 1 : 0.82))
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(item == selected ? Color.primary.opacity(0.22) : Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
    }

    private func requestCode() {
        Task { await viewModel.requestCode() }
    }

    private func signInWithPassword() {
        Task {
            await viewModel.signInWithPassword()
            if case .authenticated = viewModel.sessionStore.state {
                onAuthorized()
            }
        }
    }

    private func verify() {
        Task {
            await viewModel.verifyCode()
            if case .authenticated = viewModel.sessionStore.state {
                onAuthorized()
            }
        }
    }

    private func linkTelegram() {
        Task {
            guard let telegramStartURL = await viewModel.requestTelegramPairingLink() else { return }
            openURL(telegramStartURL)
        }
    }

    private func resetBackendConfiguration() {
        container.resetRESTBaseURL()
    }

}

private struct AuthenticationBackdrop: View {
    var body: some View {
        AppTheme.background.ignoresSafeArea()
    }
}

private struct AuthenticationCardSurface: View {
    let cornerRadius: CGFloat
    var fill = AppTheme.surface

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(fill)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.border, lineWidth: 0.7)
            }
    }
}

private struct CompactActionButtonStyleModifier: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content.buttonStyle(
                LiquidGlassProminentButtonStyle(
                    tint: AppTheme.primary,
                    secondaryTint: AppTheme.coral,
                    height: 54
                )
            )
        } else {
            content.buttonStyle(
                LiquidGlassSecondaryButtonStyle(
                    tint: .white,
                    secondaryTint: AppTheme.aqua,
                    height: 54
                )
            )
        }
    }
}

private struct DemoAccountCard: View {
    let account: AuthDemoAccount
    let isSelected: Bool
    let onSelect: () -> Void
    let onQuickSignIn: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onSelect) {
                HStack(spacing: 14) {
                    Circle()
                        .fill(AppTheme.raised)
                        .frame(width: 54, height: 54)
                        .overlay {
                            Image(systemName: "person.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(AppTheme.aqua)
                        }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(account.displayName)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(account.contact)
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.muted)
                        Text("Пароль:  \(account.password)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.secondary)
                    }

                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            Button(action: onQuickSignIn) {
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(AppTheme.onAction)
                    .frame(width: 44, height: 44)
                    .liquidGlassCircle(
                        tint: AppTheme.primary,
                        secondaryTint: AppTheme.aqua,
                        innerDarkness: 0.46
                    )
            }
            .buttonStyle(.plain)
        }
        .frame(maxHeight: .infinity)
        .padding(16)
        .liquidGlassCard(
            cornerRadius: 24,
            tint: isSelected ? AppTheme.coral : AppTheme.primary,
            secondaryTint: AppTheme.aqua,
            innerDarkness: 0.36
        )
    }
}
