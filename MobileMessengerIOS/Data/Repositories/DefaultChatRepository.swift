import Foundation

public final class DefaultChatRepository: ChatRepository {
    private let store: ChatLocalStore
    private let remote: ChatNetworking
    private let realtime: ChatRealtimeService
    private let analytics: AnalyticsService
    private let reachability: ReachabilityService
    private let fileManager: FileManager
    private let pendingMediaDirectory: URL
    private let attachmentNamespace: UUID
    private let plaintextAllowed: @Sendable () async throws -> Bool
    private let lifetime = RepositoryLifetime()
    private let pendingSendCoordinator = PendingSendCoordinator()
    private let activeChatSubscriptions = ActiveChatSubscriptionRegistry()
    private let chatSyncCoordinator = ChatSyncCoordinator()
    private var reachabilityTask: Task<Void, Never>?
    private var realtimeTask: Task<Void, Never>?
    private var connectionStateTask: Task<Void, Never>?

    public init(
        store: ChatLocalStore,
        remote: ChatNetworking,
        realtime: ChatRealtimeService,
        analytics: AnalyticsService,
        reachability: ReachabilityService,
        fileManager: FileManager = .default,
        pendingMediaDirectory: URL? = nil,
        attachmentNamespace: UUID = UUID(),
        plaintextAllowed: @escaping @Sendable () async throws -> Bool = { true }
    ) {
        self.store = store
        self.remote = remote
        self.realtime = realtime
        self.analytics = analytics
        self.reachability = reachability
        self.fileManager = fileManager
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        self.pendingMediaDirectory = pendingMediaDirectory
            ?? appSupport.appendingPathComponent("MobileMessengerIOS", isDirectory: true)
        self.attachmentNamespace = attachmentNamespace
        self.plaintextAllowed = plaintextAllowed

        reachabilityTask = Task { [weak self] in
            await self?.observeReachability()
        }
        realtimeTask = Task { [weak self] in
            await self?.observeRealtime()
        }
        connectionStateTask = Task { [weak self] in
            await self?.observeRealtimeConnectionState()
        }
        Task { [weak self] in
            await self?.retryAllPendingMessages()
        }
    }

    deinit {
        reachabilityTask?.cancel()
        realtimeTask?.cancel()
        connectionStateTask?.cancel()
    }

    public func createChat(title: String, participantContacts: [String]) async throws -> Chat {
        let chat = try await remote.createChat(title: title, participantContacts: participantContacts).asDomainChat()
        try lifetime.requireActive()
        try await store.upsert(chats: [chat])
        return chat
    }

    public func deleteChat(chatID: UUID) async throws {
        try await remote.deleteChat(chatID: chatID)
        try lifetime.requireActive()
        try await store.removeChat(id: chatID)
    }

    public func cachedChats(searchQuery: String?) async -> [Chat] {
        (try? await store.fetchChats(searchQuery: searchQuery)) ?? []
    }

    public func listChats(searchQuery: String?) async throws -> [Chat] {
        do {
            let chats = try await remote.listChats(searchQuery: searchQuery).map { try $0.asDomainChat() }
            try lifetime.requireActive()
            try await store.upsert(chats: chats)
            return try await store.fetchChats(searchQuery: searchQuery)
        } catch {
            try lifetime.requireActive()
            let cached = try await store.fetchChats(searchQuery: searchQuery)
            guard !cached.isEmpty else { throw error }
            analytics.track(error: error, context: "chat_list_remote_fallback")
            return cached
        }
    }

    public func observeChats() -> AsyncStream<[Chat]> {
        store.observeChats()
    }

    public func cachedHistory(for chatID: UUID, limit: Int, before messageID: UUID?) async -> [Message] {
        (try? await store.loadMessages(for: chatID, limit: limit, before: messageID)) ?? []
    }

    public func observeMessages(for chatID: UUID) async -> AsyncStream<Message> {
        let storeEvents = store.observeMessages(for: chatID)
        let registration = await activeChatSubscriptions.add(chatID: chatID)

        if registration.isFirstForChat {
            realtime.connect(to: chatID)
            realtime.activate()
        }

        // The initial history request finishes before ChatViewModel opens this stream.
        // Subscribe first, then reconcile the bounded latest page so an event that lands
        // in that gap is recovered without reloading the full history per event.
        await synchronizeLatestMessages(for: chatID, context: "chat_open_gap_sync")

        return AsyncStream { [weak self] continuation in
            let forwardingTask = Task {
                for await message in storeEvents {
                    guard !Task.isCancelled else { break }
                    guard message.id.chatID == chatID else { continue }
                    continuation.yield(message)
                }
                continuation.finish()
            }

            continuation.onTermination = { [weak self] _ in
                forwardingTask.cancel()
                Task {
                    await self?.finishObservingMessages(
                        chatID: chatID,
                        token: registration.token
                    )
                }
            }
        }
    }

    public func loadHistory(for chatID: UUID, limit: Int, before messageID: UUID?) async throws -> [Message] {
        do {
            let messages = try await remote.loadMessages(chatID: chatID, limit: limit, before: messageID).map { $0.asDomainMessage() }
            try lifetime.requireActive()
            try await store.ensureChatExists(id: chatID, title: "Диалог")
            try await store.upsert(messages: messages, for: chatID)
            return try await store.loadMessages(for: chatID, limit: limit, before: messageID)
        } catch {
            try lifetime.requireActive()
            let cached = try await store.loadMessages(for: chatID, limit: limit, before: messageID)
            guard !cached.isEmpty else { throw error }
            analytics.track(error: error, context: "chat_history_remote_fallback")
            return cached
        }
    }

    public func sendMessage(chatID: UUID, text: String, localID: UUID?) async throws -> Message {
        try await requirePlaintextTransport()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf16.count <= 4_000 else {
            throw AppError.network(description: "Сообщение должно содержать от 1 до 4000 символов")
        }
        let local = localID ?? UUID()
        let optimistic = Message(
            id: Message.Identifier(chatID: chatID, messageID: local),
            localID: local,
            authorID: SessionStore.Constants.currentUserID,
            authorName: SessionStore.Constants.currentUserDisplayName,
            kind: .text,
            text: text,
            createdAt: Date(),
            status: .sending
        )
        try await store.ensureChatExists(id: chatID, title: "Диалог")
        try await store.append(message: optimistic, for: chatID)
        Task { [weak self] in
            await self?.attemptDelivery(of: optimistic)
        }
        return optimistic
    }

    public func sendImageMessage(chatID: UUID, imageData: Data, caption: String?, localID: UUID?) async throws -> Message {
        try await requirePlaintextTransport()
        let local = localID ?? UUID()
        let (localFileURL, createdFile) = try savePendingMedia(
            data: imageData, directory: pendingImagesDirectory(), localID: local, fileExtension: "jpg"
        )
        let optimistic = Message(
            id: Message.Identifier(chatID: chatID, messageID: local),
            localID: local,
            authorID: SessionStore.Constants.currentUserID,
            authorName: SessionStore.Constants.currentUserDisplayName,
            kind: .image,
            text: caption ?? "",
            createdAt: Date(),
            status: .sending,
            attachments: [
                MessageAttachment(
                    id: local,
                    kind: .image,
                    url: nil,
                    localPath: localFileURL,
                    thumbnailURL: nil,
                    fileSize: Int64(imageData.count)
                )
            ]
        )
        do {
            try lifetime.requireActive()
            try await store.ensureChatExists(id: chatID, title: "Диалог")
            try await store.append(message: optimistic, for: chatID)
        } catch {
            // No durable queue record references this file after failed enqueue.
            if createdFile {
                try? fileManager.removeItem(at: localFileURL)
            }
            throw error
        }
        Task { [weak self] in
            await self?.attemptDelivery(of: optimistic)
        }
        return optimistic
    }

    public func sendAudioMessage(
        chatID: UUID,
        audioData: Data,
        localID: UUID?
    ) async throws -> Message {
        try await requirePlaintextTransport()
        guard !audioData.isEmpty, audioData.count <= 20_000_000 else {
            throw AppError.network(description: "Некорректный размер голосового сообщения")
        }
        let local = localID ?? UUID()
        let (localFileURL, createdFile) = try savePendingMedia(
            data: audioData, directory: pendingAudioDirectory(), localID: local, fileExtension: "m4a"
        )
        let optimistic = Message(
            id: Message.Identifier(chatID: chatID, messageID: local),
            localID: local,
            authorID: SessionStore.Constants.currentUserID,
            authorName: SessionStore.Constants.currentUserDisplayName,
            kind: .audio,
            text: "",
            createdAt: Date(),
            status: .sending,
            attachments: [
                MessageAttachment(
                    id: local,
                    kind: .audio,
                    url: nil,
                    localPath: localFileURL,
                    thumbnailURL: nil,
                    fileSize: Int64(audioData.count)
                )
            ]
        )
        do {
            try lifetime.requireActive()
            try await store.ensureChatExists(id: chatID, title: "Диалог")
            try await store.append(message: optimistic, for: chatID)
        } catch {
            // No durable queue record references this file after failed enqueue.
            if createdFile {
                try? fileManager.removeItem(at: localFileURL)
            }
            throw error
        }
        Task { [weak self] in
            await self?.attemptDelivery(of: optimistic)
        }
        return optimistic
    }

    public func editMessage(chatID: UUID, messageID: UUID, text: String) async throws -> Message {
        try await requirePlaintextTransport()
        let updated = try await remote.editMessage(chatID: chatID, messageID: messageID, text: text).asDomainMessage()
        try lifetime.requireActive()
        try await store.append(message: updated, for: chatID)
        return updated
    }

    public func deleteMessage(chatID: UUID, messageID: UUID) async throws -> Message {
        try await requirePlaintextTransport()
        let deleted = try await remote.deleteMessage(chatID: chatID, messageID: messageID).asDomainMessage()
        try lifetime.requireActive()
        try await store.append(message: deleted, for: chatID)
        return deleted
    }

    public func setTyping(chatID: UUID, isTyping: Bool) async {
        await realtime.setTyping(chatID: chatID, isTyping: isTyping)
    }

    public func retryPendingMessages(for chatID: UUID) async {
        do {
            let pending = try await store.pendingMessages(in: chatID)
            for message in pending.sorted(by: { $0.createdAt < $1.createdAt }) {
                try lifetime.requireActive()
                try? await store.updateStatus(forLocalID: message.localID, in: chatID, status: .sending)
                await attemptDelivery(of: message)
            }
            let refreshed = try await remote.loadMessages(chatID: chatID, limit: 100, before: nil).map { $0.asDomainMessage() }
            try lifetime.requireActive()
            try await store.upsert(messages: refreshed, for: chatID)
        } catch {
            analytics.track(error: error, context: "retryPendingMessages")
        }
    }

    public func refreshForForeground() async {
        await retryAllPendingMessages()
        do {
            let chats = try await remote.listChats(searchQuery: nil).map { try $0.asDomainChat() }
            try lifetime.requireActive()
            try await store.upsert(chats: chats)
        } catch {
            analytics.track(error: error, context: "foreground_refresh_chats")
        }
    }

    public func invalidateSession() {
        lifetime.invalidate()
        reachabilityTask?.cancel()
        realtimeTask?.cancel()
        connectionStateTask?.cancel()
    }

    public func resetLocalState() async {
        invalidateSession()
        do {
            try await store.invalidate()
        } catch {
            analytics.track(error: error, context: "reset_local_state")
        }
        // These files have their own lifetime; resetting the message index does not
        // remove them. Clean both app-owned queues even if resetting metadata failed.
        for directory in [pendingImagesDirectory(), pendingAudioDirectory()] {
            do {
                try fileManager.removeItem(at: directory)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                continue
            } catch {
                analytics.track(error: error, context: "reset_pending_media")
            }
        }
    }

    public func markMessage(_ messageID: UUID, in chatID: UUID, with status: MessageStatus) async throws {
        if status == .read {
            try await requirePlaintextTransport()
            // Use the existing acknowledged API rather than marking the cache
            // read on an unacknowledged fire-and-forget socket send.
            try await remote.markRead(chatID: chatID, messageID: messageID)
            try lifetime.requireActive()
            try await store.markIncomingRead(through: messageID, in: chatID)
            return
        }
        try lifetime.requireActive()
        try await store.updateStatus(for: messageID, in: chatID, status: status)
    }

    private func requirePlaintextTransport() async throws {
        try lifetime.requireActive()
        guard try await plaintextAllowed() else {
            throw AppError.network(description: "Для этого аккаунта используйте защищённую переписку")
        }
        try lifetime.requireActive()
    }

    private func attemptDelivery(of message: Message) async {
        guard lifetime.isActive else { return }
        guard await pendingSendCoordinator.begin(localID: message.localID) else { return }

        guard reachability.isReachable else {
            await pendingSendCoordinator.finish(localID: message.localID)
            return
        }

        do {
            try await requirePlaintextTransport()
            let deliveredMessage: Message
            var deliveredMediaFile: URL?
            switch message.kind {
            case .text:
                deliveredMessage = try await realtime.sendMessage(
                    chatID: message.id.chatID,
                    kind: .text,
                    text: message.text,
                    mediaID: nil,
                    clientMessageID: message.localID
                )
            case .image, .audio:
                let attachmentKind: MessageAttachment.Kind = message.kind == .audio ? .audio : .image
                let mimeType = message.kind == .audio ? "audio/mp4" : "image/jpeg"
                let localFileURL = message.attachments.first(where: { $0.kind == attachmentKind })?.localPath
                guard let localFileURL else {
                    try await store.updateStatus(forLocalID: message.localID, in: message.id.chatID, status: .failed)
                    await pendingSendCoordinator.finish(localID: message.localID)
                    return
                }
                let data = try Data(contentsOf: localFileURL)
                try lifetime.requireActive()
                let upload = try await remote.requestUploadURL(
                    mimeType: mimeType,
                    sizeBytes: data.count,
                    width: nil,
                    height: nil
                )
                try await requirePlaintextTransport()
                let etag = try await remote.uploadImage(
                    to: upload.uploadURL,
                    data: data,
                    mimeType: mimeType
                )
                try lifetime.requireActive()
                try await remote.confirmUpload(mediaID: upload.mediaID, etag: etag)
                try lifetime.requireActive()
                deliveredMessage = try await realtime.sendMessage(
                    chatID: message.id.chatID,
                    kind: message.kind,
                    text: message.text.isEmpty ? nil : message.text,
                    mediaID: upload.mediaID,
                    clientMessageID: message.localID
                )
                deliveredMediaFile = localFileURL
            }

            try lifetime.requireActive()
            try await store.replaceMessage(localID: message.localID, in: message.id.chatID, with: deliveredMessage)
            // Keep media available if the acknowledged message cannot be persisted.
            if let deliveredMediaFile {
                try? fileManager.removeItem(at: deliveredMediaFile)
            }
            analytics.track(event: AppAnalyticsEvent(kind: .messageSent, metadata: [
                "chatID": message.id.chatID.uuidString,
                "kind": message.kind.rawValue
            ]))
        } catch {
            if lifetime.isActive, reachability.isReachable {
                try? await store.updateStatus(forLocalID: message.localID, in: message.id.chatID, status: .failed)
            }
            analytics.track(error: error, context: "send_message_delivery")
        }

        await pendingSendCoordinator.finish(localID: message.localID)
    }

    private func observeReachability() async {
        for await isReachable in reachability.observe() {
            guard lifetime.isActive else { break }
            guard isReachable else { continue }
            await retryAllPendingMessages()
        }
    }

    private func observeRealtime() async {
        for await envelope in realtime.observeAllEvents() {
            guard lifetime.isActive else { break }
            switch envelope.event {
            case .chatCreated(let chat):
                try? await store.upsert(chats: [chat])
            case .chatDeleted:
                try? await store.removeChat(id: envelope.chatID)
            case .message(let message):
                guard message.id.chatID == envelope.chatID else { continue }
                try? await store.ensureChatExists(id: envelope.chatID, title: "Диалог")
                try? await store.append(message: message, for: envelope.chatID)
            case .messageUpdated(let message):
                guard message.id.chatID == envelope.chatID else { continue }
                try? await store.ensureChatExists(id: envelope.chatID, title: "Диалог")
                try? await store.append(message: message, for: envelope.chatID)
            case .messageDeleted(let message):
                guard message.id.chatID == envelope.chatID else { continue }
                try? await store.ensureChatExists(id: envelope.chatID, title: "Диалог")
                try? await store.append(message: message, for: envelope.chatID)
            case .messageRead(let messageID):
                try? await store.updateStatus(for: messageID, in: envelope.chatID, status: .read)
            case .typing(let participants):
                try? await store.ensureChatExists(id: envelope.chatID, title: "Диалог")
                try? await store.updateTypingParticipants(participants, in: envelope.chatID)
            case .connected, .disconnected:
                break
            }
        }
    }

    private func observeRealtimeConnectionState() async {
        var hasObservedConnectedState = false
        for await state in realtime.observeConnectionState() {
            guard lifetime.isActive else { break }
            guard case .connected = state else { continue }
            await retryAllPendingMessages()

            if hasObservedConnectedState {
                let chatIDs = await activeChatSubscriptions.activeChatIDs()
                for chatID in chatIDs {
                    await synchronizeLatestMessages(
                        for: chatID,
                        context: "chat_reconnect_gap_sync"
                    )
                }
            }
            hasObservedConnectedState = true
        }
    }

    private func finishObservingMessages(chatID: UUID, token: UUID) async {
        guard await activeChatSubscriptions.remove(chatID: chatID, token: token) else {
            return
        }
        realtime.disconnect(from: chatID)
    }

    private func synchronizeLatestMessages(for chatID: UUID, context: String) async {
        guard await chatSyncCoordinator.begin(chatID: chatID) else { return }

        do {
            let messages = try await remote.loadMessages(
                chatID: chatID,
                limit: 200,
                before: nil
            ).map { $0.asDomainMessage() }
            try lifetime.requireActive()
            let validatedMessages = messages.filter { $0.id.chatID == chatID }
            if !validatedMessages.isEmpty {
                try await store.ensureChatExists(id: chatID, title: "Диалог")
                try await store.upsert(messages: validatedMessages, for: chatID)
            }
        } catch {
            analytics.track(error: error, context: context)
        }

        await chatSyncCoordinator.finish(chatID: chatID)
    }

    private func retryAllPendingMessages() async {
        do {
            let pending = try await store.allPendingMessages()
            let chatIDs = Set(pending.map(\.id.chatID))
            for chatID in chatIDs {
                await retryPendingMessages(for: chatID)
            }
        } catch {
            analytics.track(error: error, context: "retry_all_pending_messages")
        }
    }

    private func savePendingMedia(
        data: Data, directory: URL, localID: UUID, fileExtension: String
    ) throws -> (URL, Bool) {
        try preparePendingDirectory(directory)
        let url = directory.appendingPathComponent(localID.uuidString + "." + fileExtension)
        if fileManager.fileExists(atPath: url.path) {
            // Idempotent local ID reuse must not erase media from an earlier,
            // already persisted pending message when a second enqueue fails.
            guard try Data(contentsOf: url) == data else {
                throw AppError.storage(description: "В очереди уже есть другое вложение")
            }
            return (url, false)
        }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return (url, true)
    }

    private func pendingImagesDirectory() -> URL {
        pendingMediaDirectory.appendingPathComponent("pending-images", isDirectory: true)
            .appendingPathComponent(attachmentNamespace.uuidString, isDirectory: true)
    }

    private func pendingAudioDirectory() -> URL {
        pendingMediaDirectory.appendingPathComponent("pending-audio", isDirectory: true)
            .appendingPathComponent(attachmentNamespace.uuidString, isDirectory: true)
    }

    private func preparePendingDirectory(_ directory: URL) throws {
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        var protectedDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(values)
    }
}

extension ServerChat {
    func asDomainChat() throws -> Chat {
        Chat(
            id: id,
            title: title,
            lastMessagePreview: lastMessagePreview,
            lastActivity: lastActivity,
            unreadCount: unreadCount,
            typingParticipants: typingParticipants,
            participantNames: participantNames,
            participantCount: participantCount
        )
    }
}

private final class RepositoryLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    func invalidate() {
        lock.lock()
        active = false
        lock.unlock()
    }

    func requireActive() throws {
        guard isActive else { throw CancellationError() }
    }
}

private actor PendingSendCoordinator {
    private var inFlight: Set<UUID> = []

    func begin(localID: UUID) -> Bool {
        inFlight.insert(localID).inserted
    }

    func finish(localID: UUID) {
        inFlight.remove(localID)
    }
}

private actor ActiveChatSubscriptionRegistry {
    struct Registration: Sendable {
        let token: UUID
        let isFirstForChat: Bool
    }

    private var tokensByChatID: [UUID: Set<UUID>] = [:]

    func add(chatID: UUID) -> Registration {
        let token = UUID()
        let isFirstForChat = tokensByChatID[chatID]?.isEmpty != false
        tokensByChatID[chatID, default: []].insert(token)
        return Registration(token: token, isFirstForChat: isFirstForChat)
    }

    /// Returns true only when the removed token was the last observer for the chat.
    func remove(chatID: UUID, token: UUID) -> Bool {
        guard tokensByChatID[chatID]?.remove(token) != nil else { return false }
        guard tokensByChatID[chatID]?.isEmpty == true else { return false }
        tokensByChatID[chatID] = nil
        return true
    }

    func activeChatIDs() -> [UUID] {
        Array(tokensByChatID.keys)
    }
}

private actor ChatSyncCoordinator {
    private var inFlightChatIDs: Set<UUID> = []

    func begin(chatID: UUID) -> Bool {
        inFlightChatIDs.insert(chatID).inserted
    }

    func finish(chatID: UUID) {
        inFlightChatIDs.remove(chatID)
    }
}
