import Foundation

public struct ChatListItem: Identifiable, Hashable {
    public let id: UUID
    public let title: String
    public let lastMessagePreview: String?
    public let updatedAt: Date
    public let unreadCount: Int
    public let typingParticipants: [String]
    public let participantNames: [String]
    public let participantCount: Int

    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    public var initials: String {
        let words = title.split(separator: " ")
        if let first = words.first, let last = words.dropFirst().first {
            return String(first.prefix(1)) + String(last.prefix(1))
        }
        return title.isEmpty ? "" : String(title.prefix(2))
    }

    public var relativeDateString: String {
        Self.formatter.localizedString(for: updatedAt, relativeTo: Date())
    }

    public var isGroup: Bool {
        participantCount > 2
    }

    public var participantsSummary: String? {
        guard isGroup else { return nil }
        let visibleNames = participantNames.prefix(3)
        guard !visibleNames.isEmpty else {
            return "\(participantCount) участников"
        }

        let extraCount = max(0, participantNames.count - visibleNames.count)
        let suffix = extraCount > 0 ? " +\(extraCount)" : ""
        return visibleNames.joined(separator: ", ") + suffix
    }

    public init(
        id: UUID,
        title: String,
        lastMessagePreview: String?,
        updatedAt: Date,
        unreadCount: Int,
        typingParticipants: [String],
        participantNames: [String],
        participantCount: Int
    ) {
        self.id = id
        self.title = title
        self.lastMessagePreview = lastMessagePreview
        self.updatedAt = updatedAt
        self.unreadCount = unreadCount
        self.typingParticipants = typingParticipants
        self.participantNames = participantNames
        self.participantCount = participantCount
    }

    public init(chat: Chat) {
        self.init(
            id: chat.id,
            title: chat.title,
            lastMessagePreview: chat.lastMessagePreview,
            updatedAt: chat.lastActivity,
            unreadCount: chat.unreadCount,
            typingParticipants: chat.typingParticipants,
            participantNames: chat.participantNames,
            participantCount: chat.participantCount
        )
    }
}

@MainActor
public final class ChatListViewModel: ObservableObject {
    @Published public private(set) var chats: [ChatListItem] = []
    @Published public private(set) var availableContacts: [ContactDTO] = []
    @Published public var searchQuery: String = "" {
        didSet { scheduleSearch() }
    }
    @Published public var isLoading = false
    @Published public var isShowingError = false
    @Published public private(set) var errorMessage = "Не удалось загрузить список чатов"
    @Published public private(set) var isCreatingChat = false
    @Published public private(set) var isLoadingCreateContacts = false
    @Published public private(set) var createContactsError: String?

    private let loadProtectedChats: (() async throws -> [Chat])?
    private let loadChats: LoadChatListUseCase
    private let observeChats: ObserveChatListUseCase
    private let createChatUseCase: CreateChatUseCase
    private let deleteChatUseCase: DeleteChatUseCase
    private let contactsService: ContactsNetworking
    private let analytics: AnalyticsService
    private var searchTask: Task<Void, Never>?
    private var observeTask: Task<Void, Never>?
    private var hasLoadedCreateContacts = false
    private var deletingChatIDs: Set<UUID> = []
    private var allChats: [Chat] = []

    public init(
        loadChats: LoadChatListUseCase,
        observeChats: ObserveChatListUseCase,
        createChat: CreateChatUseCase,
        deleteChat: DeleteChatUseCase,
        contactsService: ContactsNetworking,
        analytics: AnalyticsService,
        loadProtectedChats: (() async throws -> [Chat])? = nil
    ) {
        self.loadProtectedChats = loadProtectedChats
        self.loadChats = loadChats
        self.observeChats = observeChats
        self.createChatUseCase = createChat
        self.deleteChatUseCase = deleteChat
        self.contactsService = contactsService
        self.analytics = analytics
    }

    public func onAppear() {
        // Protected lists use only current Matrix metadata, never legacy cached previews.
        if loadProtectedChats != nil {
            Task { await refresh() }
            return
        }
        guard observeTask == nil else { return }
        observeTask = Task { [weak self] in
            await self?.bindChats()
        }
        Task { await loadLocalFirstContent() }
    }

    public func refresh() async {
        isLoading = chats.isEmpty
        do {
            if let loadProtectedChats {
                applyChats(try await loadProtectedChats())
            } else {
                applyChats(try await loadChats(searchQuery: searchQuery.isEmpty ? nil : searchQuery))
            }
            isShowingError = false
        } catch {
            errorMessage = AppError.presentableMessage(for: error)
            isShowingError = true
            analytics.track(error: error, context: "chat_list_load")
        }
        isLoading = false
    }

    private func loadLocalFirstContent() async {
        let query = searchQuery.isEmpty ? nil : searchQuery
        let cachedChats = await loadChats.cached(searchQuery: query)
        if !cachedChats.isEmpty {
            applyChats(cachedChats)
            isShowingError = false
        }
        await refresh()
    }

    @discardableResult
    public func createChat(title: String, participantContacts: [String]) async -> ChatListItem? {
        guard !isCreatingChat else { return nil }
        isCreatingChat = true
        defer { isCreatingChat = false }

        do {
            let chat = try await createChatUseCase(title: title, participantContacts: participantContacts)
            let item = ChatListItem(chat: chat)
            chats.removeAll { $0.id == item.id }
            chats.insert(item, at: 0)
            allChats.removeAll { $0.id == chat.id }
            allChats.insert(chat, at: 0)
            return item
        } catch {
            errorMessage = AppError.presentableMessage(for: error)
            isShowingError = true
            analytics.track(error: error, context: "chat_create")
            return nil
        }
    }

    public func loadCreateContactsIfNeeded(force: Bool = false) async {
        guard force || !hasLoadedCreateContacts else { return }
        guard !isLoadingCreateContacts else { return }

        isLoadingCreateContacts = true
        defer { isLoadingCreateContacts = false }

        do {
            let contacts = try await contactsService.listContacts()
                .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            availableContacts = contacts
            createContactsError = nil
            hasLoadedCreateContacts = true
        } catch {
            createContactsError = AppError.presentableMessage(for: error)
            analytics.track(error: error, context: "group_contacts_load")
        }
    }

    @discardableResult
    public func deleteChat(_ chat: ChatListItem) async -> Bool {
        guard !deletingChatIDs.contains(chat.id) else { return false }
        deletingChatIDs.insert(chat.id)
        defer { deletingChatIDs.remove(chat.id) }

        do {
            try await deleteChatUseCase(chatID: chat.id)
            allChats.removeAll { $0.id == chat.id }
            applyCurrentFilter()
            isShowingError = false
            return true
        } catch {
            errorMessage = AppError.presentableMessage(for: error)
            isShowingError = true
            analytics.track(error: error, context: "chat_delete")
            return false
        }
    }

    private func scheduleSearch() {
        applyCurrentFilter()
        guard loadProtectedChats == nil else { return }
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private func bindChats() async {
        for await chats in observeChats() {
            await MainActor.run {
                applyChats(chats)
            }
        }
    }

    private func applyChats(_ chats: [Chat]) {
        allChats = chats
        applyCurrentFilter()
    }

    private func applyCurrentFilter() {
        let normalizedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visibleChats = allChats.filter { chat in
            guard !normalizedQuery.isEmpty else { return true }
            return chat.title.lowercased().contains(normalizedQuery) ||
            (chat.lastMessagePreview?.lowercased().contains(normalizedQuery) ?? false) ||
            chat.participantNames.contains(where: { $0.lowercased().contains(normalizedQuery) })
        }
        chats = visibleChats.map(ChatListItem.init(chat:))
    }
}
