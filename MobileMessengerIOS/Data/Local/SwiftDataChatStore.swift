import Foundation

public actor SwiftDataChatStore: @preconcurrency ChatLocalStore {
    private var chats: [UUID: ChatRecord] = [:]
    private var messageStreams: [UUID: [UUID: AsyncStream<Message>.Continuation]] = [:]
    private var chatStreams: [UUID: AsyncStream<[Chat]>.Continuation] = [:]
    private let storageURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var persistenceTask: Task<Void, Never>?
    private var persistenceGeneration = 0
    private var isInvalidated = false
    private static let persistenceDelayNanoseconds: UInt64 = 300_000_000

    public init(storageURL: URL? = nil, namespace: UUID? = nil) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder

        self.decoder = .mobileMessengerISO8601()

        let defaultURL = namespace.map { Self.sessionURL($0, relativeTo: Self.defaultStorageURL()) }
            ?? Self.defaultStorageURL()
        self.storageURL = storageURL ?? defaultURL
        self.chats = Self.loadState(from: self.storageURL, using: decoder)
    }

    public func ensureChatExists(id: UUID, title: String) async throws {
        try requireActive()
        if chats[id] == nil {
            chats[id] = ChatRecord(
                id: id,
                title: title,
                lastMessagePreview: nil,
                lastActivity: Date(),
                unreadCount: 0,
                typingParticipants: [],
                participantNames: [],
                participantCount: 1,
                messages: []
            )
            schedulePersistence()
        }
    }

    public func removeChat(id: UUID) async throws {
        try requireActive()
        let removedRecord = chats.removeValue(forKey: id)
        let messageContinuations = messageStreams.removeValue(forKey: id)

        guard removedRecord != nil || messageContinuations != nil else {
            return
        }

        try persistImmediately()
        broadcastChats()
        messageContinuations?.values.forEach { $0.finish() }
    }

    public func upsert(chats: [Chat]) async throws {
        try requireActive()
        for chat in chats {
            var record = self.chats[chat.id] ?? ChatRecord(
                id: chat.id,
                title: chat.title,
                lastMessagePreview: chat.lastMessagePreview,
                lastActivity: chat.lastActivity,
                unreadCount: chat.unreadCount,
                typingParticipants: chat.typingParticipants,
                participantNames: chat.participantNames,
                participantCount: chat.participantCount,
                messages: []
            )
            record.merge(chat: chat)
            self.chats[chat.id] = record
        }
        schedulePersistence()
        broadcastChats()
    }

    public func upsert(messages: [Message], for chatID: UUID) async throws {
        try requireActive()
        guard !messages.isEmpty else { return }

        let previous = chats[chatID]
        var record = previous ?? Self.makeRecord(
            chatID: chatID,
            title: "Диалог",
            lastActivity: messages[0].createdAt
        )
        let requiresImmediatePersistence = record.upsert(messages: messages)
        chats[chatID] = record

        if requiresImmediatePersistence {
            try persistOutboxMutation(for: chatID, previous: previous)
        } else {
            schedulePersistence()
        }
        broadcastChats()
        for message in messages {
            messageStreams[chatID]?.values.forEach { $0.yield(message) }
        }
    }

    public func append(message: Message, for chatID: UUID) async throws {
        try requireActive()
        let previous = chats[chatID]
        let matchingMessageWasPending = previous?.messages.contains(where: {
            ($0.id == message.id || $0.localID == message.localID) &&
            Self.isPending($0.status)
        }) ?? false
        try merge(message: message, into: chatID)
        if Self.isPending(message.status) || matchingMessageWasPending {
            try persistOutboxMutation(for: chatID, previous: previous)
        } else {
            schedulePersistence()
        }
        broadcastChats()
        messageStreams[chatID]?.values.forEach { $0.yield(message) }
    }

    public func replaceMessage(localID: UUID, in chatID: UUID, with message: Message) async throws {
        try requireActive()
        // An acknowledgement may complete after a deleted chat or session reset.
        // Never recreate a conversation from an acknowledgement to a discarded send.
        guard message.id.chatID == chatID,
              var record = chats[chatID],
              record.messages.contains(where: {
                  $0.localID == localID && $0.authorID == message.authorID
              }) else {
            return
        }
        let previous = record
        record.replace(localID: localID, with: message)
        chats[chatID] = record
        try persistOutboxMutation(for: chatID, previous: previous)
        broadcastChats()
        messageStreams[chatID]?.values.forEach { $0.yield(message) }
    }

    public func loadMessages(for chatID: UUID, limit: Int, before messageID: UUID?) async throws -> [Message] {
        try requireActive()
        guard let record = chats[chatID] else { return [] }
        if let messageID {
            guard let index = record.messages.firstIndex(where: {
                $0.id.messageID == messageID || $0.localID == messageID
            }) else { return [] }
            let start = max(0, index - limit)
            return Array(record.messages[start..<index])
        } else {
            return Array(record.messages.suffix(limit))
        }
    }

    public func observeChats() -> AsyncStream<[Chat]> {
        AsyncStream { continuation in
            guard !isInvalidated else {
                continuation.finish()
                return
            }
            let id = UUID()
            chatStreams[id] = continuation
            continuation.yield(currentChats())
            continuation.onTermination = { _ in
                Task { await self.removeChatContinuation(id: id) }
            }
        }
    }

    public func observeMessages(for chatID: UUID) -> AsyncStream<Message> {
        AsyncStream { continuation in
            guard !isInvalidated else {
                continuation.finish()
                return
            }
            let token = UUID()
            messageStreams[chatID, default: [:]][token] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeContinuation(for: chatID, token: token) }
            }
        }
    }

    public func fetchChats(searchQuery: String?) async throws -> [Chat] {
        try requireActive()
        return currentChats(searchQuery: searchQuery)
    }

    public func updateTypingParticipants(_ participants: [String], in chatID: UUID) async throws {
        try requireActive()
        guard var record = chats[chatID] else { return }
        record.typingParticipants = participants
        chats[chatID] = record
        schedulePersistence()
        broadcastChats()
    }

    public func updateStatus(for messageID: UUID, in chatID: UUID, status: MessageStatus) async throws {
        try requireActive()
        guard var record = chats[chatID] else { return }
        guard let index = record.messages.firstIndex(where: { $0.id.messageID == messageID }) else { return }
        let previous = record
        let wasPending = Self.isPending(record.messages[index].status)
        let updated = record.messages[index].updatingStatus(status)
        record.messages[index] = updated
        record.refreshDerivedFields(messagesAreSorted: true)
        chats[chatID] = record
        if wasPending || Self.isPending(status) {
            try persistOutboxMutation(for: chatID, previous: previous)
        } else {
            schedulePersistence()
        }
        broadcastChats()
        messageStreams[chatID]?.values.forEach { $0.yield(updated) }
    }

    public func updateStatus(forLocalID localID: UUID, in chatID: UUID, status: MessageStatus) async throws {
        try requireActive()
        guard var record = chats[chatID] else { return }
        guard let index = record.messages.firstIndex(where: { $0.localID == localID }) else { return }
        let previous = record
        let wasPending = Self.isPending(record.messages[index].status)
        let updated = record.messages[index].updatingStatus(status)
        record.messages[index] = updated
        record.refreshDerivedFields(messagesAreSorted: true)
        chats[chatID] = record
        if wasPending || Self.isPending(status) {
            try persistOutboxMutation(for: chatID, previous: previous)
        } else {
            schedulePersistence()
        }
        broadcastChats()
        messageStreams[chatID]?.values.forEach { $0.yield(updated) }
    }

    public func markIncomingRead(through messageID: UUID, in chatID: UUID) async throws {
        try requireActive()
        guard var record = chats[chatID],
              let target = record.messages.first(where: { $0.id.messageID == messageID }),
              !target.isOutgoing else { return }
        var updated: [Message] = []
        for index in record.messages.indices {
            let message = record.messages[index]
            guard !message.isOutgoing, message.createdAt <= target.createdAt, message.status != .read else { continue }
            let read = message.updatingStatus(.read)
            record.messages[index] = read
            updated.append(read)
        }
        guard !updated.isEmpty else { return }
        record.refreshDerivedFields(messagesAreSorted: true)
        chats[chatID] = record
        schedulePersistence()
        broadcastChats()
        updated.forEach { message in
            messageStreams[chatID]?.values.forEach { $0.yield(message) }
        }
    }

    public func pendingMessages(in chatID: UUID) async throws -> [Message] {
        try requireActive()
        guard let record = chats[chatID] else { return [] }
        return record.messages.filter { message in
            message.isOutgoing && Self.isPending(message.status)
        }
    }

    public func allPendingMessages() async throws -> [Message] {
        try requireActive()
        return chats.values
            .flatMap(\.messages)
            .filter { $0.isOutgoing && Self.isPending($0.status) }
            .sorted(by: Self.sortMessages)
    }

    public func purgeMessages(olderThan date: Date) async throws {
        try requireActive()
        for (chatID, var record) in chats {
            record.messages.removeAll { $0.createdAt < date }
            record.refreshDerivedFields(messagesAreSorted: true)
            chats[chatID] = record
        }
        try persistImmediately()
        broadcastChats()
    }

    public func reset() async throws {
        chats = [:]
        try persistImmediately()
        broadcastChats()
    }

    public func invalidate() async throws {
        isInvalidated = true
        defer {
            chatStreams.values.forEach { $0.finish() }
            chatStreams.removeAll()
            messageStreams.values.flatMap(\.values).forEach { $0.finish() }
            messageStreams.removeAll()
        }
        try await reset()
    }

    private func requireActive() throws {
        guard !isInvalidated else { throw CancellationError() }
    }

    private func removeContinuation(for chatID: UUID, token: UUID) {
        messageStreams[chatID]?[token] = nil
        if messageStreams[chatID]?.isEmpty == true {
            messageStreams[chatID] = nil
        }
    }

    private func removeChatContinuation(id: UUID) {
        chatStreams[id] = nil
    }

    private func merge(message: Message, into chatID: UUID) throws {
        var record = chats[chatID] ?? Self.makeRecord(
            chatID: chatID,
            title: "Диалог",
            lastActivity: message.createdAt
        )
        record.upsert(message: message)
        chats[chatID] = record
    }

    private static func makeRecord(
        chatID: UUID,
        title: String,
        lastActivity: Date
    ) -> ChatRecord {
        ChatRecord(
            id: chatID,
            title: title,
            lastMessagePreview: nil,
            lastActivity: lastActivity,
            unreadCount: 0,
            typingParticipants: [],
            participantNames: [],
            participantCount: 1,
            messages: []
        )
    }

    private static func sortMessages(lhs: Message, rhs: Message) -> Bool {
        if lhs.createdAt == rhs.createdAt {
            return lhs.id.messageID.uuidString < rhs.id.messageID.uuidString
        }
        return lhs.createdAt < rhs.createdAt
    }

    private static func prepareDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        var protectedDirectory = directory
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(resourceValues)
    }

    private func persistState() throws {
        try Self.prepareDirectory(storageURL.deletingLastPathComponent())
        let payload = PersistedState(chats: Array(chats.values))
        let data = try encoder.encode(payload)
        try data.write(to: storageURL, options: [.atomic, .completeFileProtection])
    }

    /// A thrown atomic file write must not leave an unseen in-memory pending
    /// message for the background retry loop. Otherwise the composer retains a
    /// draft while the rejected submission may later be sent as a duplicate.
    private func persistOutboxMutation(for chatID: UUID, previous: ChatRecord?) throws {
        do {
            try persistImmediately()
        } catch {
            chats[chatID] = previous
            // Preserve earlier non-outbox changes whose debounce was cancelled.
            schedulePersistence()
            throw error
        }
    }

    private func persistImmediately() throws {
        persistenceGeneration += 1
        persistenceTask?.cancel()
        persistenceTask = nil
        try persistState()
    }

    private func schedulePersistence() {
        persistenceGeneration += 1
        let generation = persistenceGeneration
        persistenceTask?.cancel()
        persistenceTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.persistenceDelayNanoseconds)
            } catch {
                return
            }
            await self?.persistScheduledState(generation: generation)
        }
    }

    private func persistScheduledState(generation: Int) {
        guard generation == persistenceGeneration else { return }
        persistenceTask = nil
        try? persistState()
    }

    private func broadcastChats() {
        guard !chatStreams.isEmpty else { return }
        let snapshot = currentChats()
        chatStreams.values.forEach { continuation in
            continuation.yield(snapshot)
        }
    }

    private func currentChats(searchQuery: String? = nil) -> [Chat] {
        let normalizedQuery = searchQuery?.lowercased()
        return chats.values
            .map { $0.toChat() }
            .filter { chat in
                guard let normalizedQuery, !normalizedQuery.isEmpty else { return true }
                return chat.title.lowercased().contains(normalizedQuery) ||
                (chat.lastMessagePreview?.lowercased().contains(normalizedQuery) ?? false) ||
                chat.participantNames.contains(where: { $0.lowercased().contains(normalizedQuery) })
            }
            .sorted { lhs, rhs in
                if lhs.lastActivity == rhs.lastActivity {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.lastActivity > rhs.lastActivity
            }
    }

    private static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ??
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("MobileMessengerIOS", isDirectory: true)
            .appendingPathComponent("chat-store.json", isDirectory: false)
    }

    private static func sessionURL(_ namespace: UUID, relativeTo legacyURL: URL) -> URL {
        legacyURL.deletingLastPathComponent()
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(namespace.uuidString, isDirectory: true)
            .appendingPathComponent("chat-store.json")
    }

    // Old snapshots have no account ID. Only an outgoing message identifies its owner.
    static func migrateLegacyOutbox(owner: UUID, namespace: UUID, legacyURL: URL = defaultStorageURL()) throws {
        let files = FileManager.default
        let destination = sessionURL(namespace, relativeTo: legacyURL)
        guard files.fileExists(atPath: legacyURL.path) else { return }
        let decoder = JSONDecoder.mobileMessengerISO8601()
        let snapshot = try decoder.decode(PersistedState.self, from: Data(contentsOf: legacyURL))
        var restored: [UUID: ChatRecord] = [:]
        if files.fileExists(atPath: destination.path) {
            let existing = try decoder.decode(PersistedState.self, from: Data(contentsOf: destination))
            for chat in existing.chats { restored[chat.id] = chat }
        }
        var copiedFiles: [URL] = []
        var importedIDs = Set<Message.Identifier>()
        for chat in snapshot.chats {
            var record = restored[chat.id] ?? makeRecord(chatID: chat.id, title: chat.title, lastActivity: chat.lastActivity)
            let initialCount = record.messages.count
            let knownIDs = Set(record.messages.map(\.localID))
            let knownMessages = Set(record.messages.map(\.id))
            for message in chat.messages where message.authorID == owner && message.id.chatID == chat.id && isPending(message.status) {
                guard !knownIDs.contains(message.localID), !knownMessages.contains(message.id) else { continue }
                if message.kind == .text {
                    importedIDs.insert(message.id)
                    record.messages.append(message.replacingContent(text: message.text, attachments: []))
                    continue
                }
                // Rebuild the path under Application Support. Sandbox container URLs can change on upgrade.
                let image = message.kind == .image
                let directory = legacyURL.deletingLastPathComponent().appendingPathComponent(image ? "pending-images" : "pending-audio")
                let name = message.localID.uuidString + (image ? ".jpg" : ".m4a")
                let source = directory.appendingPathComponent(name)
                guard files.fileExists(atPath: source.path),
                      try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
                let folder = directory.appendingPathComponent(namespace.uuidString, isDirectory: true)
                try prepareDirectory(folder)
                let target = folder.appendingPathComponent(name)
                try Data(contentsOf: source).write(to: target, options: [.atomic, .completeFileProtection])
                let attachment = MessageAttachment(id: message.localID, kind: image ? .image : .audio, url: nil,
                                                   localPath: target, fileSize: message.attachments.first?.fileSize)
                record.messages.append(message.replacingContent(text: message.text, attachments: [attachment]))
                importedIDs.insert(message.id)
                copiedFiles.append(source)
            }
            if record.messages.count > initialCount {
                record.refreshDerivedFields()
                restored[chat.id] = record
            }
        }
        guard !importedIDs.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try prepareDirectory(destination.deletingLastPathComponent())
        let updated = PersistedState(chats: Array(restored.values))
        try encoder.encode(updated).write(to: destination, options: [.atomic, .completeFileProtection])

        // The source remains recoverable until the new snapshot is committed.
        let remaining = PersistedState(chats: snapshot.chats.compactMap { original in
            var chat = original
            chat.messages.removeAll { $0.authorID == owner && importedIDs.contains($0.id) }
            guard chat.messages.count != original.messages.count else { return original }
            guard !chat.messages.isEmpty else { return nil }
            chat.refreshDerivedFields()
            return chat
        })
        try encoder.encode(remaining).write(to: legacyURL, options: [.atomic, .completeFileProtection])
        for source in copiedFiles { try files.removeItem(at: source) }
    }

    private static func loadState(from url: URL, using decoder: JSONDecoder) -> [UUID: ChatRecord] {
        guard let data = try? Data(contentsOf: url),
              let payload = try? decoder.decode(PersistedState.self, from: data) else {
            return [:]
        }
        return payload.chats.reduce(into: [:]) { partialResult, record in
            var normalizedRecord = record
            normalizedRecord.normalize()
            partialResult[normalizedRecord.id] = normalizedRecord
        }
    }

    private static func isPending(_ status: MessageStatus) -> Bool {
        switch status {
        case .sending, .failed:
            return true
        case .sent, .delivered, .read:
            return false
        }
    }

    private struct PersistedState: Codable {
        var chats: [ChatRecord]
    }

    private struct ChatRecord: Codable {
        var id: UUID
        var title: String
        var lastMessagePreview: String?
        var lastActivity: Date
        var unreadCount: Int
        var typingParticipants: [String]
        var participantNames: [String]
        var participantCount: Int
        var messages: [Message]

        func toChat() -> Chat {
            return Chat(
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

        mutating func merge(chat: Chat) {
            title = chat.title
            unreadCount = chat.unreadCount
            typingParticipants = chat.typingParticipants
            participantNames = chat.participantNames
            participantCount = max(chat.participantCount, 1)

            let latestLocalMessage = messages.last
            if let latestLocalMessage, latestLocalMessage.createdAt >= chat.lastActivity {
                lastActivity = latestLocalMessage.createdAt
                lastMessagePreview = Self.preview(for: latestLocalMessage)
            } else {
                lastActivity = chat.lastActivity
                lastMessagePreview = chat.lastMessagePreview
            }
        }

        mutating func upsert(message: Message) {
            if let index = messages.firstIndex(where: { $0.id == message.id || $0.localID == message.localID }) {
                messages.remove(at: index)
            }
            messages.insert(message, at: insertionIndex(for: message))
            refreshDerivedFields(messagesAreSorted: true)
        }

        /// Returns whether this batch changes the pending outbox and must be saved immediately.
        mutating func upsert(messages newMessages: [Message]) -> Bool {
            let capacity = messages.count + newMessages.count
            var indexByMessageID = Dictionary<Message.Identifier, Int>(minimumCapacity: capacity)
            var indexByLocalID = Dictionary<UUID, Int>(minimumCapacity: capacity)
            var pendingMessageIDs = Set<Message.Identifier>()
            var pendingLocalIDs = Set<UUID>()
            for (index, message) in messages.enumerated() {
                indexByMessageID[message.id] = index
                indexByLocalID[message.localID] = index
                if SwiftDataChatStore.isPending(message.status) {
                    pendingMessageIDs.insert(message.id)
                    pendingLocalIDs.insert(message.localID)
                }
            }

            // Preserve the pre-merge identities: acknowledgements can change either ID.
            let requiresImmediatePersistence = newMessages.contains { message in
                SwiftDataChatStore.isPending(message.status) ||
                    pendingMessageIDs.contains(message.id) ||
                    pendingLocalIDs.contains(message.localID)
            }
            for message in newMessages {
                let index = indexByMessageID[message.id] ?? indexByLocalID[message.localID]
                if let index {
                    let previous = messages[index]
                    indexByMessageID[previous.id] = nil
                    indexByLocalID[previous.localID] = nil
                    messages[index] = message
                    indexByMessageID[message.id] = index
                    indexByLocalID[message.localID] = index
                } else {
                    let newIndex = messages.endIndex
                    messages.append(message)
                    indexByMessageID[message.id] = newIndex
                    indexByLocalID[message.localID] = newIndex
                }
            }

            messages.sort(by: SwiftDataChatStore.sortMessages)
            refreshDerivedFields(messagesAreSorted: true)
            return requiresImmediatePersistence
        }

        mutating func replace(localID: UUID, with message: Message) {
            if let index = messages.firstIndex(where: { $0.localID == localID || $0.id == message.id }) {
                messages.remove(at: index)
            }
            messages.insert(message, at: insertionIndex(for: message))
            refreshDerivedFields(messagesAreSorted: true)
        }

        mutating func refreshDerivedFields(messagesAreSorted: Bool = false) {
            if !messagesAreSorted {
                messages.sort(by: SwiftDataChatStore.sortMessages)
            }
            if let lastMessage = messages.last {
                lastActivity = lastMessage.createdAt
                lastMessagePreview = Self.preview(for: lastMessage)
            }
            unreadCount = messages.reduce(into: 0) { count, message in
                if !message.isOutgoing && message.status != .read {
                    count += 1
                }
            }
        }

        mutating func normalize() {
            messages.sort(by: SwiftDataChatStore.sortMessages)
        }

        private func insertionIndex(for message: Message) -> Int {
            var lowerBound = messages.startIndex
            var upperBound = messages.endIndex
            while lowerBound < upperBound {
                let middle = lowerBound + (upperBound - lowerBound) / 2
                if SwiftDataChatStore.sortMessages(lhs: messages[middle], rhs: message) {
                    lowerBound = middle + 1
                } else {
                    upperBound = middle
                }
            }
            return lowerBound
        }

        private static func preview(for message: Message) -> String? {
            if message.deletedAt != nil {
                return "Сообщение удалено"
            }
            if !message.text.isEmpty {
                return message.text
            }
            if message.kind == .image {
                return "Фото"
            }
            return nil
        }
    }
}
