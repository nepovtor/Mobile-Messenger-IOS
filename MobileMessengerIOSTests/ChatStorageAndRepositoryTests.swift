@testable import MobileMessengerIOS
import XCTest

@MainActor
final class ChatStorageAndRepositoryTests: XCTestCase {
    func testBatchPersistsPendingAndAcknowledgementByEitherIDImmediately() async throws {
        for matchByLocalID in [true, false] {
            let url = temporaryStoreURL()
            defer { try? FileManager.default.removeItem(at: url) }
            let store = SwiftDataChatStore(storageURL: url)
            let chatID = UUID()
            let pending = Message(
                id: .init(chatID: chatID, messageID: UUID()),
                localID: UUID(),
                authorID: SessionStore.Constants.currentUserID,
                authorName: "Вы",
                text: "В очереди",
                createdAt: Date(timeIntervalSince1970: 1_750_000_000),
                status: matchByLocalID ? .sending : .failed
            )
            try await store.upsert(messages: [pending], for: chatID)
            let queued = try await SwiftDataChatStore(storageURL: url)
                .loadMessages(for: chatID, limit: 10, before: nil)
            XCTAssertEqual(queued, [pending])

            let confirmed = Message(
                id: .init(chatID: chatID, messageID: matchByLocalID ? UUID() : pending.id.messageID),
                localID: matchByLocalID ? pending.localID : UUID(),
                authorID: pending.authorID,
                authorName: pending.authorName,
                text: "Принято",
                createdAt: pending.createdAt.addingTimeInterval(1),
                status: .sent
            )
            try await store.upsert(messages: [confirmed], for: chatID)
            let restored = try await SwiftDataChatStore(storageURL: url)
                .loadMessages(for: chatID, limit: 10, before: nil)
            XCTAssertEqual(restored, [confirmed])
        }
    }

    func testBatchMergePreservesOrderingUnreadCountAndLastWriteWins() async throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SwiftDataChatStore(storageURL: url)
        let chatID = UUID()
        let authorID = UUID()
        func incoming(_ text: String, at second: TimeInterval) -> Message {
            Message(
                id: .init(chatID: chatID, messageID: UUID()),
                localID: UUID(),
                authorID: authorID,
                authorName: "Анна",
                text: text,
                createdAt: Date(timeIntervalSince1970: second),
                status: .delivered
            )
        }
        let old = incoming("Раньше", at: 1)
        let recent = incoming("Новое", at: 2)
        let read = old.updatingStatus(.read)
        try await store.upsert(messages: [recent, old, read], for: chatID)
        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        let chat = try await store.fetchChats(searchQuery: nil).first
        XCTAssertEqual(messages, [read, recent])
        XCTAssertEqual(chat?.unreadCount, 1)
        XCTAssertEqual(chat?.lastMessagePreview, recent.text)
        XCTAssertEqual(chat?.lastActivity, recent.createdAt)
    }

    func testDuplicateMessageIsIgnored() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let chatID = UUID()
        let serverID = UUID()
        let localID = UUID()

        try await store.ensureChatExists(id: chatID, title: "Диалог")
        try await store.append(
            message: Message(
                id: Message.Identifier(chatID: chatID, messageID: serverID),
                localID: localID,
                authorID: UUID(),
                authorName: "Анна",
                kind: .text,
                text: "One",
                createdAt: Date(),
                status: .sending
            ),
            for: chatID
        )
        try await store.append(
            message: Message(
                id: Message.Identifier(chatID: chatID, messageID: serverID),
                localID: localID,
                authorID: UUID(),
                authorName: "Анна",
                kind: .text,
                text: "Two",
                createdAt: Date(),
                status: .sent
            ),
            for: chatID
        )

        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.text, "Two")
        XCTAssertEqual(messages.first?.status, .sent)
    }

    func testDuplicateClientMessageIdentifierIsIgnored() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let chatID = UUID()
        let firstServerID = UUID()
        let secondServerID = UUID()
        let localID = UUID()

        try await store.ensureChatExists(id: chatID, title: "Диалог")
        try await store.append(
            message: Message(
                id: Message.Identifier(chatID: chatID, messageID: firstServerID),
                localID: localID,
                authorID: UUID(),
                authorName: "Анна",
                kind: .text,
                text: "First",
                createdAt: Date(),
                status: .sending
            ),
            for: chatID
        )
        try await store.append(
            message: Message(
                id: Message.Identifier(chatID: chatID, messageID: secondServerID),
                localID: localID,
                authorID: UUID(),
                authorName: "Анна",
                kind: .text,
                text: "Second",
                createdAt: Date().addingTimeInterval(1),
                status: .sent
            ),
            for: chatID
        )

        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.id.messageID, secondServerID)
        XCTAssertEqual(messages.first?.text, "Second")
    }

    func testTerminatingOldMessageStreamDoesNotDetachReopenedObserver() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let chatID = UUID()
        let oldStream = await store.observeMessages(for: chatID)
        let oldTask = Task {
            for await _ in oldStream {}
        }
        oldTask.cancel()

        let reopenedStream = await store.observeMessages(for: chatID)
        let received = expectation(description: "reopened stream receives message")
        let reopenedTask = Task {
            for await message in reopenedStream {
                XCTAssertEqual(message.id.chatID, chatID)
                received.fulfill()
                break
            }
        }

        // Let the old stream's asynchronous termination callback run after the new
        // observer has registered. Its token must not remove the reopened observer.
        await Task.yield()
        try await store.append(
            message: Message(
                id: Message.Identifier(chatID: chatID, messageID: UUID()),
                localID: UUID(),
                authorID: UUID(),
                authorName: "Анна",
                kind: .text,
                text: "Still live",
                createdAt: Date(),
                status: .delivered
            ),
            for: chatID
        )

        await fulfillment(of: [received], timeout: 1.0)
        reopenedTask.cancel()
    }

    func testRemoteCacheUpdatesArePersistedAfterDebounce() async throws {
        let storageURL = temporaryStoreURL()
        let store = SwiftDataChatStore(storageURL: storageURL)
        let chat = Chat(
            id: UUID(),
            title: "Отложенный кэш",
            lastMessagePreview: "Сообщение",
            lastActivity: Date(),
            unreadCount: 1
        )

        try await store.upsert(chats: [chat])
        try await Task.sleep(nanoseconds: 400_000_000)

        let restoredStore = SwiftDataChatStore(storageURL: storageURL)
        let restoredChats = try await restoredStore.fetchChats(searchQuery: nil)
        XCTAssertEqual(restoredChats.count, 1)
        XCTAssertEqual(restoredChats.first?.id, chat.id)
        XCTAssertEqual(restoredChats.first?.title, chat.title)
        XCTAssertEqual(restoredChats.first?.unreadCount, chat.unreadCount)
    }

    func testPendingOutgoingMessageIsPersistedImmediately() async throws {
        let storageURL = temporaryStoreURL()
        let store = SwiftDataChatStore(storageURL: storageURL)
        let chatID = UUID()
        let pending = Message(
            id: Message.Identifier(chatID: chatID, messageID: UUID()),
            localID: UUID(),
            authorID: SessionStore.Constants.currentUserID,
            authorName: SessionStore.Constants.currentUserDisplayName,
            kind: .text,
            text: "Офлайн",
            createdAt: Date(),
            status: .sending
        )

        try await store.append(message: pending, for: chatID)

        let restoredStore = SwiftDataChatStore(storageURL: storageURL)
        let restoredMessages = try await restoredStore.loadMessages(
            for: chatID,
            limit: 10,
            before: nil
        )
        XCTAssertEqual(restoredMessages.count, 1)
        XCTAssertEqual(restoredMessages.first?.id, pending.id)
        XCTAssertEqual(restoredMessages.first?.localID, pending.localID)
        XCTAssertEqual(restoredMessages.first?.status, .sending)
    }

    func testRepositoryResetRemovesPendingMediaAndPreservesOtherFiles() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SwiftDataChatStore(storageURL: directory.appendingPathComponent("chat-store.json"))
        let repository = DefaultChatRepository(
            store: store,
            remote: ChatNetworkingStub(),
            realtime: RealtimeServiceStub(),
            analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: false),
            pendingMediaDirectory: directory
        )

        let chatID = UUID()
        let image = try await repository.sendImageMessage(
            chatID: chatID, imageData: Data([1]), caption: nil, localID: nil
        )
        let audio = try await repository.sendAudioMessage(
            chatID: chatID, audioData: Data([2]), localID: nil
        )
        let photoURL = try XCTUnwrap(image.attachments.first?.localPath)
        let audioURL = try XCTUnwrap(audio.attachments.first?.localPath)
        let unrelatedFile = directory.appendingPathComponent("unrelated.txt")
        try Data([3]).write(to: unrelatedFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: photoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path))

        await repository.resetLocalState()
        await repository.resetLocalState() // An empty outbox is also a valid reset.

        XCTAssertFalse(FileManager.default.fileExists(atPath: photoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedFile.path))
        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertTrue(messages.isEmpty)
    }

    func testLateAcknowledgementsCannotRestoreResetCache() async throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SwiftDataChatStore(storageURL: url)
        let chatID = UUID()
        let localID = UUID()
        let authorID = SessionStore.Constants.currentUserID
        let pending = Message(
            id: .init(chatID: chatID, messageID: UUID()),
            localID: localID,
            authorID: authorID,
            authorName: "Вы",
            text: "Pending",
            createdAt: Date(timeIntervalSince1970: 1_750_000_000),
            status: .sending
        )
        let acknowledgement = Message(
            id: .init(chatID: chatID, messageID: UUID()),
            localID: localID,
            authorID: authorID,
            authorName: "Вы",
            text: pending.text,
            createdAt: pending.createdAt,
            status: .sent
        )
        try await store.upsert(messages: [pending], for: chatID)
        try await store.replaceMessage(localID: localID, in: chatID, with: acknowledgement)
        let completed = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(completed, [acknowledgement])

        try await store.reset()
        try await store.replaceMessage(localID: localID, in: chatID, with: acknowledgement)
        let resetChats = try await store.fetchChats(searchQuery: nil)
        XCTAssertTrue(resetChats.isEmpty)

        try await store.ensureChatExists(id: chatID, title: "Another session")
        try await store.replaceMessage(localID: localID, in: chatID, with: acknowledgement)
        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertTrue(messages.isEmpty)
    }

    func testFailedSendChangesMessageStateToFailed() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let realtime = RealtimeServiceStub(sendError: AppError.network(description: "ws down"))
        let repository = DefaultChatRepository(
            store: store,
            remote: ChatNetworkingStub(),
            realtime: realtime,
            analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: true)
        )

        let chatID = UUID()
        _ = try await repository.sendMessage(chatID: chatID, text: "Fail me", localID: UUID())

        let messages = try await waitForMessages(in: store, chatID: chatID)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.status, .failed)
    }

    func testRetryFailedMessageDoesNotCreateDuplicate() async throws {
        SessionStore.Constants.currentUserID = try XCTUnwrap(UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
        SessionStore.Constants.currentUserDisplayName = "Вы"
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let realtime = SequencedRealtimeServiceStub(
            outcomes: [
                .failure(AppError.network(description: "ws down")),
                .success(
                    Message(
                        id: Message.Identifier(chatID: UUID(), messageID: UUID()),
                        localID: UUID(),
                        authorID: SessionStore.Constants.currentUserID,
                        authorName: SessionStore.Constants.currentUserDisplayName,
                        kind: .text,
                        text: "Recovered",
                        createdAt: Date(),
                        status: .sent
                    )
                ),
            ]
        )
        let repository = DefaultChatRepository(
            store: store,
            remote: ChatNetworkingStub(),
            realtime: realtime,
            analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: true)
        )

        let chatID = UUID()
        let localID = UUID()
        let optimistic = try await repository.sendMessage(chatID: chatID, text: "Recovered", localID: localID)
        _ = optimistic

        let failedMessages = try await waitForMessages(in: store, chatID: chatID)
        XCTAssertEqual(failedMessages.count, 1)
        XCTAssertEqual(failedMessages.first?.status, .failed)

        let serverMessage = Message(
            id: Message.Identifier(chatID: chatID, messageID: UUID()),
            localID: localID,
            authorID: SessionStore.Constants.currentUserID,
            authorName: SessionStore.Constants.currentUserDisplayName,
            kind: .text,
            text: "Recovered",
            createdAt: Date().addingTimeInterval(1),
            status: .sent
        )
        realtime.replaceNextSuccess(with: serverMessage)
        await repository.retryPendingMessages(for: chatID)

        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.localID, localID)
        XCTAssertEqual(messages.first?.status, .sent)
        XCTAssertEqual(messages.first?.text, "Recovered")
    }

    func testSessionLogoutClearsTokenAndUserIdentity() throws {
        let tokenStore = InMemoryTokenStore()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let sessionStore = SessionStore(tokenStore: tokenStore, defaults: defaults)
        let userID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))

        sessionStore.authenticate(with: "demo-token", userID: userID, displayName: "Анна Demo")
        sessionStore.logout()

        XCTAssertNil(tokenStore.retrieveToken())
        XCTAssertNil(sessionStore.authToken)
        XCTAssertNil(sessionStore.currentUserID)
        XCTAssertEqual(sessionStore.state, .unauthenticated)
    }

    func testUserSwitchClearsOldChatsBeforeLoadingNextAccount() async throws {
        let tokenStore = InMemoryTokenStore()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let sessionStore = SessionStore(tokenStore: tokenStore, defaults: defaults)
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let chatID = UUID()
        let userA = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))
        let userB = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-CCCC-DDDD-EEEE-FFFFFFFFFFFF"))

        sessionStore.authenticate(with: "token-a", userID: userA, displayName: "Анна Demo")
        try await store.ensureChatExists(id: chatID, title: "Анна и Борис")
        try await store.append(
            message: Message(
                id: Message.Identifier(chatID: chatID, messageID: UUID()),
                localID: UUID(),
                authorID: userA,
                authorName: "Анна Demo",
                kind: .text,
                text: "A only",
                createdAt: Date(),
                status: .sent
            ),
            for: chatID
        )

        sessionStore.logout()
        try await store.reset()
        sessionStore.authenticate(with: "token-b", userID: userB, displayName: "Борис Demo")
        let chats = try await store.fetchChats(searchQuery: nil)
        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)

        XCTAssertTrue(chats.isEmpty)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertEqual(sessionStore.currentUserID, userB)
    }

    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
    }

    private func waitForMessages(
        in store: SwiftDataChatStore,
        chatID: UUID
    ) async throws -> [Message] {
        for _ in 0 ..< 20 {
            let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
            if let first = messages.first, first.status == .failed {
                return messages
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return try await store.loadMessages(for: chatID, limit: 10, before: nil)
    }
}
