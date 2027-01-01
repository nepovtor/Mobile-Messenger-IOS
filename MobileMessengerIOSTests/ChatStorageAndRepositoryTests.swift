@testable import MobileMessengerIOS
import XCTest

@MainActor
final class ChatStorageAndRepositoryTests: XCTestCase {
    func testInterruptedOutboxMigrationRetriesOnlyInRestoredSession() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let tokens = InMemoryTokenStore()
        let owner = UUID()
        tokens.store(token: "existing")
        defaults.set(owner.uuidString, forKey: SessionStore.Constants.userIDKey)
        defaults.set("Анна", forKey: SessionStore.Constants.displayNameKey)
        let original = SessionStore(tokenStore: tokens, defaults: defaults)
        XCTAssertThrowsError(try original.restorePendingOutbox { _, _ in throw CocoaError(.fileWriteOutOfSpace) })

        let restarted = SessionStore(tokenStore: tokens, defaults: defaults)
        var calls = 0
        restarted.restorePendingOutbox { user, namespace in
            calls += 1
            XCTAssertEqual(user, owner)
            XCTAssertEqual(namespace, original.cacheNamespace)
        }
        XCTAssertEqual(calls, 1)
        restarted.restorePendingOutbox { _, _ in XCTFail("A successful migration must not run again") }
        restarted.authenticate(with: "new", userID: UUID(), displayName: "Другой")
        restarted.restorePendingOutbox { _, _ in XCTFail("Never import into a different session") }
    }

    func testUpgradeRecoversOnlyRestoredOwnersPendingMessagesAndMedia() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacyURL = root.appendingPathComponent("chat-store.json")
        let legacy = SwiftDataChatStore(storageURL: legacyURL)
        let owner = UUID(), chatID = UUID(), namespace = UUID()
        func message(_ author: UUID, _ kind: Message.Kind, _ status: MessageStatus) throws -> Message {
            let localID = UUID()
            var attachments: [MessageAttachment] = []
            if kind != .text {
                let directory = root.appendingPathComponent(kind == .image ? "pending-images" : "pending-audio")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent(localID.uuidString + (kind == .image ? ".jpg" : ".m4a"))
                try Data([1, 2, 3]).write(to: url)
                attachments = [MessageAttachment(id: localID, kind: kind == .image ? .image : .audio, url: nil, localPath: url)]
            }
            return Message(id: .init(chatID: chatID, messageID: localID), localID: localID, authorID: author,
                           authorName: "Вы", kind: kind, text: "Тест", createdAt: Date(),
                           status: status, attachments: attachments)
        }
        let pending = try [message(owner, .text, .sending), message(owner, .image, .failed), message(owner, .audio, .sending)]
        let foreign = try message(UUID(), .image, .sending)
        let sent = try message(owner, .text, .sent)
        try await legacy.upsert(messages: pending + [foreign, sent], for: chatID)
        let url = root.appendingPathComponent("sessions/\(namespace.uuidString)/chat-store.json")
        let newer = try message(owner, .text, .sending)
        try await SwiftDataChatStore(storageURL: url).append(message: newer, for: chatID)
        try SwiftDataChatStore.migrateLegacyOutbox(owner: owner, namespace: namespace, legacyURL: legacyURL)
        let upgraded = SwiftDataChatStore(storageURL: url)
        let messages = try await upgraded.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(Set(messages.map(\.localID)), Set((pending + [newer]).map(\.localID)))
        for item in messages where item.kind != .text {
            let file = try XCTUnwrap(item.attachments.first?.localPath)
            XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, namespace.uuidString)
            XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(foreign.attachments.first?.localPath).path))
        try await upgraded.reset()
        try SwiftDataChatStore.migrateLegacyOutbox(owner: owner, namespace: namespace, legacyURL: legacyURL)
        let afterReset = try await SwiftDataChatStore(storageURL: url).fetchChats(searchQuery: nil)
        XCTAssertTrue(afterReset.isEmpty)
    }

    func testFailedDurableEnqueueIsNotRetriedFromInMemoryOutbox() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blockedDirectory = root.appendingPathComponent("blocked")
        try Data([1]).write(to: blockedDirectory)
        let store = SwiftDataChatStore(storageURL: blockedDirectory.appendingPathComponent("chat-store.json"))
        let chatID = UUID()
        let localID = UUID()
        let message = Message(id: .init(chatID: chatID, messageID: localID), localID: localID,
                              authorID: SessionStore.Constants.currentUserID, authorName: "Вы",
                              text: "Черновик", createdAt: Date(), status: .sending)
        do {
            try await store.append(message: message, for: chatID)
            XCTFail("Enqueue must fail when the cache path cannot be written")
        } catch {}
        let pending = try await store.allPendingMessages()
        let history = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertTrue(pending.isEmpty)
        XCTAssertTrue(history.isEmpty)

        try FileManager.default.removeItem(at: blockedDirectory)
        try await store.append(message: message, for: chatID)
        let restored = SwiftDataChatStore(storageURL: blockedDirectory.appendingPathComponent("chat-store.json"))
        let recovered = try await restored.pendingMessages(in: chatID)
        XCTAssertEqual(recovered.map(\.localID), [localID])
    }

    func testRejectedMediaEnqueueDeletesOnlyItsUnreferencedLocalFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blockedDirectory = root.appendingPathComponent("blocked")
        try Data([1]).write(to: blockedDirectory)
        let namespace = UUID(), chatID = UUID()
        let store = SwiftDataChatStore(storageURL: blockedDirectory.appendingPathComponent("chat-store.json"))
        let repository = DefaultChatRepository(store: store, remote: ChatNetworkingStub(),
            realtime: RealtimeServiceStub(sendError: nil), analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: false), pendingMediaDirectory: root,
            attachmentNamespace: namespace)
        let imageID = UUID(), audioID = UUID()
        do {
            _ = try await repository.sendImageMessage(chatID: chatID, imageData: Data([1]),
                                                      caption: nil, localID: imageID)
            XCTFail("The image queue is not durable")
        } catch {}
        do {
            _ = try await repository.sendAudioMessage(chatID: chatID, audioData: Data([2]), localID: audioID)
            XCTFail("The audio queue is not durable")
        } catch {}
        let pending = try await store.allPendingMessages()
        XCTAssertTrue(pending.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(
            "pending-images/\(namespace.uuidString)/\(imageID.uuidString).jpg").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(
            "pending-audio/\(namespace.uuidString)/\(audioID.uuidString).m4a").path))
        repository.invalidateSession()
    }

    func testReadCursorClearsEarlierIncomingOnlyAndPreservesOutgoingOutbox() async throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SwiftDataChatStore(storageURL: url)
        let chatID = UUID()
        func message(author: UUID, at seconds: TimeInterval, status: MessageStatus) -> Message {
            let id = UUID()
            return Message(id: .init(chatID: chatID, messageID: id), localID: id, authorID: author,
                           authorName: "Участник", text: "Тест", createdAt: Date(timeIntervalSince1970: seconds), status: status)
        }
        let sender = UUID()
        let first = message(author: sender, at: 1, status: .delivered)
        let pending = message(author: SessionStore.Constants.currentUserID, at: 2, status: .sending)
        let target = message(author: sender, at: 3, status: .delivered)
        let unread = message(author: sender, at: 4, status: .delivered)
        try await store.upsert(messages: [first, pending, target, unread], for: chatID)
        try await store.markIncomingRead(through: target.id.messageID, in: chatID)
        let messages = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(messages.map(\.status), [.read, .sending, .read, .delivered])
        let pendingMessages = try await store.pendingMessages(in: chatID)
        XCTAssertEqual(pendingMessages.map(\.localID), [pending.localID])
        let chats = try await store.fetchChats(searchQuery: nil)
        XCTAssertEqual(chats.first?.unreadCount, 1)
    }

    func testReadReceiptRequiresServerAcknowledgementBeforeLocalChange() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let chatID = UUID(), messageID = UUID()
        let incoming = Message(id: .init(chatID: chatID, messageID: messageID), localID: messageID,
                               authorID: UUID(), authorName: "Другой", text: "Входящее",
                               createdAt: Date(), status: .delivered)
        try await store.append(message: incoming, for: chatID)
        var reject = true
        var acknowledgements = 0
        let remote = ChatNetworkingStub(onMarkRead: { targetChat, targetMessage in
            XCTAssertEqual(targetChat, chatID)
            XCTAssertEqual(targetMessage, messageID)
            if reject { throw AppError.unknown }
            acknowledgements += 1
        })
        let repository = DefaultChatRepository(store: store, remote: remote,
            realtime: RealtimeServiceStub(sendError: nil), analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: true))
        do {
            try await repository.markMessage(messageID, in: chatID, with: .read)
            XCTFail("Rejected server receipt must not advance the local cursor")
        } catch {}
        let before = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(before.first?.status, .delivered)
        reject = false
        try await repository.markMessage(messageID, in: chatID, with: .read)
        let after = try await store.loadMessages(for: chatID, limit: 10, before: nil)
        XCTAssertEqual(after.first?.status, .read)
        XCTAssertEqual(acknowledgements, 1)
        await repository.resetLocalState()
    }

    func testReusingPendingMediaIDCannotReplaceEarlierQueuedBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SwiftDataChatStore(storageURL: root.appendingPathComponent("chat-store.json"))
        let repository = DefaultChatRepository(store: store, remote: ChatNetworkingStub(),
            realtime: RealtimeServiceStub(sendError: nil), analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: false), pendingMediaDirectory: root)
        let chatID = UUID(), localID = UUID()
        let original = Data([4, 5, 6])
        let pending = try await repository.sendImageMessage(chatID: chatID, imageData: original,
                                                            caption: nil, localID: localID)
        do {
            _ = try await repository.sendImageMessage(chatID: chatID, imageData: Data([1]),
                                                      caption: nil, localID: localID)
            XCTFail("A different attachment cannot reuse the same local ID")
        } catch {}
        let path = try XCTUnwrap(pending.attachments.first?.localPath)
        XCTAssertEqual(try Data(contentsOf: path), original)
        let history = try await store.pendingMessages(in: chatID)
        XCTAssertEqual(history.map(\.localID), [localID])
        await repository.resetLocalState()
    }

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

    func testMatrixModeRejectsLegacyTextAndAttachmentsBeforeCaching() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let repository = DefaultChatRepository(store: store, remote: ChatNetworkingStub(),
            realtime: RealtimeServiceStub(sendError: nil), analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: true), plaintextAllowed: { false })
        let chatID = UUID()
        do { _ = try await repository.sendMessage(chatID: chatID, text: "Must stay private", localID: nil); XCTFail("Legacy text must be blocked") }
        catch { XCTAssertTrue(error.localizedDescription.contains("защищённую")) }
        do { _ = try await repository.sendImageMessage(chatID: chatID, imageData: Data([1, 2, 3]), caption: nil, localID: nil); XCTFail("Legacy image must be blocked") }
        catch { XCTAssertTrue(error.localizedDescription.contains("защищённую")) }
        do { _ = try await repository.sendAudioMessage(chatID: chatID, audioData: Data([1, 2, 3]), localID: nil); XCTFail("Legacy voice must be blocked") }
        catch { XCTAssertTrue(error.localizedDescription.contains("защищённую")) }
        let pending = try await store.pendingMessages(in: chatID)
        XCTAssertTrue(pending.isEmpty)
        await repository.resetLocalState()
    }

    func testSessionResetDeletesUnsentAttachmentFiles() async throws {
        let namespace = UUID()
        let localID = UUID()
        let repository = DefaultChatRepository(
            store: SwiftDataChatStore(storageURL: temporaryStoreURL()),
            remote: ChatNetworkingStub(), realtime: RealtimeServiceStub(sendError: nil),
            analytics: AnalyticsServiceSpy(), reachability: ReachabilityServiceStub(isReachable: false),
            attachmentNamespace: namespace
        )
        _ = try await repository.sendImageMessage(
            chatID: UUID(), imageData: Data([1, 2, 3]), caption: nil, localID: localID
        )
        let directory = try XCTUnwrap(FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first).appendingPathComponent("MobileMessengerIOS/pending-images/\(namespace.uuidString)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("\(localID.uuidString).jpg").path))
        await repository.resetLocalState()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testInvalidatedStoreRejectsDelayedWritesAndFinishesObservers() async throws {
        let storageURL = temporaryStoreURL()
        let store = SwiftDataChatStore(storageURL: storageURL)
        try await store.ensureChatExists(id: UUID(), title: "Previous session")
        let events = await store.observeChats()
        var iterator = events.makeAsyncIterator()
        _ = await iterator.next()
        try await store.invalidate()
        do {
            try await store.ensureChatExists(id: UUID(), title: "Delayed response")
            XCTFail("A delayed response must not recreate the previous session's cache")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        _ = await iterator.next()
        let ended = await iterator.next()
        XCTAssertNil(ended)
        let restored = SwiftDataChatStore(storageURL: storageURL)
        let chats = try await restored.fetchChats(searchQuery: nil)
        XCTAssertTrue(chats.isEmpty)
    }

    func testSessionNamespacesDoNotShareMessages() async throws {
        let namespaceA = UUID()
        let namespaceB = UUID()
        let storeA = SwiftDataChatStore(namespace: namespaceA)
        let storeB = SwiftDataChatStore(namespace: namespaceB)
        let chatID = UUID()
        try await storeA.ensureChatExists(id: chatID, title: "Account A")
        let otherChats = try await storeB.fetchChats(searchQuery: nil)
        XCTAssertTrue(otherChats.isEmpty)
        try await storeA.reset()
        try await storeB.reset()
    }

    func testInvalidatedRepositoryCannotSendOrUseCachedFallback() async throws {
        let store = SwiftDataChatStore(storageURL: temporaryStoreURL())
        let repository = DefaultChatRepository(
            store: store, remote: ChatNetworkingStub(),
            realtime: RealtimeServiceStub(sendError: nil),
            analytics: AnalyticsServiceSpy(),
            reachability: ReachabilityServiceStub(isReachable: true)
        )
        try await store.ensureChatExists(id: UUID(), title: "Previous account")
        repository.invalidateSession()
        do {
            _ = try await repository.listChats(searchQuery: nil)
            XCTFail("An old repository must not return cached account data")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        do {
            _ = try await repository.sendMessage(chatID: UUID(), text: "Stale", localID: nil)
            XCTFail("An old repository must not send")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        await repository.resetLocalState()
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
        let restored = SwiftDataChatStore(storageURL: directory.appendingPathComponent("chat-store.json"))
        let messages = try await restored.loadMessages(for: chatID, limit: 10, before: nil)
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

    func testPendingLogoutRetainsCredentialAndReceiptAcrossRestartUntilAcknowledgement() throws {
        let tokens = InMemoryTokenStore()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = SessionStore(tokenStore: tokens, defaults: defaults)
        let user = UUID()
        store.authenticate(with: "access", refreshToken: "retry-revocation", userID: user, displayName: "Анна")
        let oldNamespace = store.cacheNamespace
        store.beginLogout()
        XCTAssertTrue(store.isLogoutPending)
        XCTAssertNotEqual(oldNamespace, store.cacheNamespace)
        for generation in [oldNamespace, store.cacheNamespace] {
            XCTAssertFalse(store.updateCredentials(
                accessToken: "late", refreshToken: "stale", authenticatedUserID: user, generation: generation
            ))
        }
        XCTAssertEqual(store.authRefreshToken, "retry-revocation")
        let restarted = SessionStore(tokenStore: tokens, defaults: defaults)
        XCTAssertTrue(restarted.isLogoutPending)
        XCTAssertEqual(restarted.authRefreshToken, "retry-revocation")
        restarted.authenticate(with: "other", userID: UUID(), displayName: "Другой")
        XCTAssertEqual(restarted.currentUserID, user)
        restarted.logout() // Only after the remote coordinator acknowledges revocation.
        XCTAssertFalse(restarted.isLogoutPending)
        XCTAssertNil(restarted.authRefreshToken)
        XCTAssertFalse(SessionStore(tokenStore: tokens, defaults: defaults).isLogoutPending)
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
