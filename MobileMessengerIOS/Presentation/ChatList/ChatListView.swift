import SwiftUI

struct ChatListView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var unreadOnly = false
    @StateObject private var viewModel: ChatListViewModel
    @State private var isShowingCreateSheet = false
    @State private var createdChat: ChatListItem?
    @State private var pendingDeleteChat: ChatListItem?
    private let container: AppContainer
    private let matrix: NativeMatrixWorkspaceModel?

    @MainActor
    init() {
        self.init(container: .shared)
    }

    @MainActor
    init(container: AppContainer, matrix: NativeMatrixWorkspaceModel? = nil) {
        self.container = container
        self.matrix = matrix
        _viewModel = StateObject(wrappedValue: container.makeChatListViewModel(loadProtectedChats: matrix?.listChats))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ChatListBackdrop()

                List {
                    if !viewModel.isLoading && (!viewModel.chats.isEmpty || unreadOnly) {
                        Section {
                            inboxFilters
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .listRowSeparator(.hidden)
                                .listRowBackground(AppTheme.background)
                        }
                    }
                    if viewModel.isLoading {
                        Section {
                            ForEach(0..<5, id: \.self) { index in
                                ChatRowSkeleton()
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("Загрузка списка чатов")
                                    .accessibilityHidden(index != 0)
                                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.visible)
                            }
                        }
                    } else if visibleChats.isEmpty {
                        Section {
                            emptyState
                                .padding(.vertical, 16)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    } else {
                        Section {
                            ForEach(visibleChats) { chat in
                                NavigationLink(value: chat) {
                                    ChatRowView(chat: chat)
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Удалить", role: .destructive) {
                                        pendingDeleteChat = chat
                                    }
                                }
                                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                                .listRowBackground(chat.unreadCount > 0 ? AppTheme.selected : AppTheme.surface)
                                .listRowSeparator(.visible)
                                .listRowSeparatorTint(AppTheme.border.opacity(0.65))
                            }
                        } header: {
                            inboxSummary
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .refreshable { await viewModel.refresh() }
                .navigationDestination(item: $createdChat) { chat in
                    DialogueView(chat: chat, container: container)
                }
                .navigationDestination(for: ChatListItem.self) { chat in
                    DialogueView(chat: chat, container: container)
                }
                .searchable(text: $viewModel.searchQuery, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Поиск по чатам")
                .navigationTitle("Чаты")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    if let matrix {
                        ToolbarItem(placement: .topBarLeading) {
                            Menu {
                                Button("Подтвердить устройство") { Task { await matrix.requestDeviceVerification() } }
                                Button("Ключи и восстановление") { matrix.showRecoverySettings = true }
                                Button("Заблокировать") { matrix.close() }
                            } label: {
                                Label("Настройки переписки", systemImage: "ellipsis.circle")
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: { isShowingCreateSheet = true }) {
                            Label("Новая группа", systemImage: "square.and.pencil")
                        }
                        .accessibilityIdentifier("newGroupToolbarButton")
                    }
                }
                .sheet(isPresented: $isShowingCreateSheet) {
                    CreateGroupChatSheet(
                        isPresented: $isShowingCreateSheet,
                        viewModel: viewModel
                    ) { title, participantContacts in
                        if let chat = await viewModel.createChat(title: title, participantContacts: participantContacts) {
                            createdChat = chat
                            isShowingCreateSheet = false
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if viewModel.isShowingError && !viewModel.chats.isEmpty {
                        BannerView(message: viewModel.errorMessage)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    }
                }
                .task {
                    viewModel.onAppear()
                    openPendingPushChatIfPossible()
                }
                .onChange(of: viewModel.chats) { _, _ in
                    openPendingPushChatIfPossible()
                }
                .onChange(of: container.pendingPushChatID) { _, _ in
                    openPendingPushChatIfPossible()
                }
                .alert("Удалить чат?", isPresented: Binding(
                    get: { pendingDeleteChat != nil },
                    set: { isPresented in
                        if !isPresented {
                            pendingDeleteChat = nil
                        }
                    }
                )) {
                    Button("Отмена", role: .cancel) {
                        pendingDeleteChat = nil
                    }
                    Button("Удалить", role: .destructive) {
                        guard let pendingDeleteChat else { return }
                        Task {
                            let wasDeleted = await viewModel.deleteChat(pendingDeleteChat)
                            if wasDeleted {
                                container.consumePendingPushChatNavigation(for: pendingDeleteChat.id)
                            }
                        }
                        self.pendingDeleteChat = nil
                    }
                } message: {
                    Text("Чат исчезнет из вашего списка и вернётся, если в нём появятся новые сообщения.")
                }
            }
        }
    }

    private var visibleChats: [ChatListItem] {
        unreadOnly ? viewModel.chats.filter { $0.unreadCount > 0 } : viewModel.chats
    }

    private var inboxFilters: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    filterButton("Все", unread: false)
                    filterButton("Непрочитанные", unread: true)
                }
            } else {
                HStack(spacing: 8) {
                    filterButton("Все", unread: false)
                    filterButton("Непрочитанные", unread: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Фильтр чатов")
    }

    private func filterButton(_ title: String, unread: Bool) -> some View {
        let selected = unreadOnly == unread
        return Button {
            unreadOnly = unread
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? AppTheme.primary : AppTheme.muted)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? AppTheme.selected : AppTheme.control,
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? AppTheme.primary : AppTheme.controlBorder, lineWidth: 1.2)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var inboxSummary: some View {
        let searching = !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let unread = viewModel.chats.reduce(0) { $0 + max(0, $1.unreadCount) }
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(searching ? "Результаты поиска" : unreadOnly ? "Непрочитанные чаты" : "Вся переписка")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.text)
                Text("Чатов: \(visibleChats.count)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
            }
            Spacer(minLength: 8)
            if unread > 0 {
                Text("Непрочитано: \(unread)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 10)
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var emptyState: some View {
        if viewModel.isShowingError {
            ContentUnavailableView {
                Label("Не удалось загрузить чаты", systemImage: "exclamationmark.bubble")
            } description: {
                Text(viewModel.errorMessage)
            } actions: {
                Button("Повторить") {
                    Task { await viewModel.refresh() }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("retryChatsButton")
            }
            .accessibilityIdentifier("chatListLoadError")
        } else if unreadOnly {
            ContentUnavailableView {
                Label("Нет непрочитанных чатов", systemImage: "checkmark.bubble")
            } description: {
                Text("Можно вернуться к полному списку.")
            } actions: {
                Button("Показать все") { unreadOnly = false }
                    .buttonStyle(.bordered)
            }
            .accessibilityIdentifier("chatListUnreadEmpty")
        } else if !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView {
                Label("Ничего не найдено", systemImage: "magnifyingglass")
            } description: {
                Text("Попробуйте другое имя или слово из сообщения.")
            } actions: {
                Button("Очистить поиск") {
                    viewModel.searchQuery = ""
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("clearChatSearchButton")
            }
            .accessibilityIdentifier("chatListSearchEmpty")
        } else {
            ContentUnavailableView {
                Label("Пока нет чатов", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text("Начните личный чат из раздела «Контакты» или соберите группу.")
            } actions: {
                Button("Создать группу") {
                    isShowingCreateSheet = true
                }
                .buttonStyle(LiquidGlassProminentButtonStyle())
                .accessibilityIdentifier("createFirstGroupButton")
            }
            .accessibilityIdentifier("chatListEmpty")
        }
    }

    private func openPendingPushChatIfPossible() {
        guard let chatID = container.pendingPushChatID,
              let chat = viewModel.chats.first(where: { $0.id == chatID }) else {
            return
        }

        createdChat = chat
        container.consumePendingPushChatNavigation(for: chatID)
    }
}

private struct ChatRowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var container: AppContainer

    let chat: ChatListItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                avatar
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 5) {
                header

                if let participants = chat.participantsSummary {
                    Text("Группа · \(participants)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        preview
                        unreadBadge
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        preview
                            .frame(maxWidth: .infinity, alignment: .leading)
                        unreadBadge
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 13)
        .overlay(alignment: .leading) {
            if chat.unreadCount > 0 {
                RoundedRectangle(cornerRadius: 2)
                    .fill(AppTheme.primary)
                    .frame(width: 3, height: 26)
                    .offset(x: -9)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var header: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stackedHeader
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    title.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    timestamp.fixedSize(horizontal: true, vertical: false)
                }
                stackedHeader
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var stackedHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            title
            timestamp
        }
    }

    private var title: some View {
        Text(chat.title)
            .font(.headline.weight(chat.unreadCount > 0 ? .bold : .semibold))
            .foregroundStyle(AppTheme.text)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
    }

    private var timestamp: some View {
        Text(chat.relativeDateString)
            .font(.caption)
            .foregroundStyle(AppTheme.muted)
    }

    private var preview: some View {
        let isTyping = !chat.typingParticipants.isEmpty
        let text: String
        if isTyping {
            text = "Печатает: \(chat.typingParticipants.joined(separator: ", "))"
        } else if let lastMessage = chat.lastMessagePreview, !lastMessage.isEmpty {
            text = lastMessage
        } else {
            text = "Нет сообщений"
        }

        return Text(text)
            .font(.subheadline)
            .foregroundStyle(isTyping ? AppTheme.primary : AppTheme.muted)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
    }

    @ViewBuilder
    private var unreadBadge: some View {
        if chat.unreadCount > 0 {
            Text(chat.unreadCount > 99 ? "99+" : chat.unreadCount.formatted())
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(AppTheme.onAction)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(AppTheme.primary, in: Capsule())
                .fixedSize()
                .accessibilityLabel("Непрочитанных: \(chat.unreadCount)")
        }
    }

    private var avatar: some View {
        BackforthAvatar(initials: chat.initials, isGroup: chat.isGroup, size: 48)
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

private struct ChatRowSkeleton: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer

    var body: some View {
        HStack(spacing: 16) {
            SkeletonView(isActive: true)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                SkeletonView(isActive: true)
                    .frame(height: 16)
                    .clipShape(Capsule())
                SkeletonView(isActive: true)
                    .frame(height: 12)
                    .clipShape(Capsule())
            }
        }
        .padding(16)
        .liquidGlassCard(
            cornerRadius: 14,
            tint: Color.white,
            secondaryTint: AppTheme.aqua,
            innerDarkness: isHighContrastDarkActive ? 0.08 : 0
        )
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

private struct BannerView: View {
    let message: String

    var body: some View {
        HStack {
            Image(systemName: "wifi.slash")
                .foregroundStyle(AppTheme.warningInk)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
            Spacer()
        }
        .padding(12)
        .foregroundStyle(AppTheme.text)
        .liquidGlassCard(
            cornerRadius: 12,
            tint: AppTheme.warningInk,
            secondaryTint: .white,
            innerDarkness: 0.08
        )
    }
}

private struct CreateGroupChatSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: ChatListViewModel
    let onCreate: (String, [String]) async -> Void

    @State private var title: String = ""
    @State private var searchQuery: String = ""
    @State private var selectedContactIDs: Set<UUID> = []
    @State private var phoneNumbers = ""

    private var filteredContacts: [ContactDTO] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.availableContacts }

        return viewModel.availableContacts.filter { contact in
            contact.displayName.lowercased().contains(query) ||
            contact.contact.lowercased().contains(query)
        }
    }

    private var selectedContacts: [ContactDTO] {
        viewModel.availableContacts.filter { selectedContactIDs.contains($0.userID) }
    }

    private var participantContacts: [String] {
        let numbers = phoneNumbers.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
        var seen = Set<String>()
        return (selectedContacts.map(\.contact) + numbers)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var canCreate: Bool {
        !viewModel.isCreatingChat &&
        (1...120).contains(title.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count) &&
        (2...20).contains(participantContacts.count)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ChatListBackdrop()

                List {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Назовите группу и добавьте участников.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(Color.clear)
                    }

                    Section("Название") {
                        TextField("Например, Команда iOS", text: $title)
                            .accessibilityLabel("Название группы")
                            .textInputAutocapitalization(.words)
                            .listRowBackground(AppTheme.surface)
                    }

                    Section("Добавить по номеру") {
                        TextField("Номера через запятую", text: $phoneNumbers, axis: .vertical)
                            .keyboardType(.numbersAndPunctuation)
                            .listRowBackground(AppTheme.surface)
                    }

                    if viewModel.isShowingError {
                        Text(viewModel.errorMessage).foregroundStyle(.red)
                    }

                    if !selectedContacts.isEmpty {
                        Section("Выбрано: \(selectedContacts.count)") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(selectedContacts) { contact in
                                        SelectedContactChip(contact: contact) {
                                            selectedContactIDs.remove(contact.userID)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    Section {
                        if viewModel.isLoadingCreateContacts {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Загружаю контакты")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6)
                        } else if let error = viewModel.createContactsError {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(error)
                                    .font(.subheadline)
                                Button("Повторить загрузку") {
                                    Task { await viewModel.loadCreateContactsIfNeeded(force: true) }
                                }
                            }
                            .padding(.vertical, 6)
                        } else if filteredContacts.isEmpty {
                            Text(searchQuery.isEmpty ? "Нет доступных контактов для группы" : "Ничего не найдено")
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(filteredContacts) { contact in
                                let isSelected = selectedContactIDs.contains(contact.userID)
                                Button {
                                    toggleSelection(for: contact)
                                } label: {
                                    GroupContactRow(contact: contact, isSelected: isSelected)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: contact.groupSelectionLabel))
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                                .listRowBackground(isSelected ? AppTheme.selected : AppTheme.surface)
                            }
                        }
                    } header: {
                        Text("Участники")
                    } footer: {
                        Text("Добавьте от 2 до 20 участников из контактов или по номеру.")
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
            }
            .navigationTitle("Новая группа")
            .searchable(text: $searchQuery, prompt: "Поиск контактов")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { isPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать") {
                        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let contacts = participantContacts
                        Task { await onCreate(title, contacts) }
                    }
                    .disabled(!canCreate)
                }
            }
            .task {
                await viewModel.loadCreateContactsIfNeeded()
            }
        }
    }

    private func toggleSelection(for contact: ContactDTO) {
        if selectedContactIDs.contains(contact.userID) {
            selectedContactIDs.remove(contact.userID)
        } else {
            selectedContactIDs.insert(contact.userID)
        }
    }
}

private extension ContactDTO {
    var groupSelectionLabel: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return number }
        if number.isEmpty || name == number { return name }
        return "\(name), \(number)"
    }
}

private struct GroupContactRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let contact: ContactDTO
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            if !dynamicTypeSize.isAccessibilitySize {
                BackforthAvatar(initials: initials, size: 44)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(contact.displayName)
                    .font(.headline)
                    .foregroundStyle(AppTheme.text)
                Text(contact.contact)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? AppTheme.primary : AppTheme.controlBorder)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var initials: String {
        let words = contact.displayName.split(separator: " ")
        if let first = words.first, let second = words.dropFirst().first {
            return String(first.prefix(1)) + String(second.prefix(1))
        }
        return String(contact.displayName.prefix(2))
    }
}

private struct SelectedContactChip: View {
    let contact: ContactDTO
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(contact.displayName)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .accessibilityHidden(true)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Убрать из выбранных: \(contact.groupSelectionLabel)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .liquidGlassCapsule(
            tint: AppTheme.primary,
            secondaryTint: AppTheme.aqua,
            innerDarkness: 0.08
        )
    }
}

private struct ChatListBackdrop: View {
    var body: some View {
        AppTheme.background.ignoresSafeArea()
    }
}
