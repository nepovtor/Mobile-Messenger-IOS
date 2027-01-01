@testable import MobileMessengerIOS
import XCTest
import UIKit

@MainActor
final class ChatViewModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        SessionStore.Constants.currentUserID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        SessionStore.Constants.currentUserDisplayName = "Вы"
    }

    func testSendMessageShowsOfflineBannerAndKeepsOptimisticMessage() async {
        let repository = ChatRepositorySpy()
        let reachability = ReachabilityServiceStub(isReachable: false)
        let sentMessage = makeOutgoingMessage(status: .sending, text: "Привет офлайн")
        repository.sendMessageResult = sentMessage

        let viewModel = ChatViewModel(
            chatID: sentMessage.id.chatID,
            title: "Offline Chat",
            observeMessages: ObserveChatMessagesUseCase(repository: repository),
            loadHistory: LoadChatHistoryUseCase(repository: repository),
            sendMessage: SendMessageUseCase(repository: repository),
            sendImageMessage: SendImageMessageUseCase(repository: repository),
            editMessage: EditMessageUseCase(repository: repository),
            deleteMessage: DeleteMessageUseCase(repository: repository),
            setTyping: SetTypingUseCase(repository: repository),
            retryPending: RetryPendingMessagesUseCase(repository: repository),
            markStatus: MarkMessageStatusUseCase(repository: repository),
            analytics: AnalyticsServiceSpy(),
            reachability: reachability
        )

        viewModel.onAppear()
        await Task.yield()

        let sendExpectation = expectation(description: "send message invoked")
        repository.onSendMessage = { _, _, _ in
            sendExpectation.fulfill()
        }

        viewModel.inputText = sentMessage.text
        viewModel.sendMessage()

        await fulfillment(of: [sendExpectation], timeout: 1.0)
        await Task.yield()

        XCTAssertEqual(viewModel.messages.count, 1)
        XCTAssertEqual(viewModel.messages.first?.localID, sentMessage.localID)
        XCTAssertEqual(viewModel.messages.first?.status, .sending)
        XCTAssertEqual(viewModel.inputText, "")

        guard case .offline? = viewModel.banner else {
            return XCTFail("Expected offline banner")
        }
    }

    func testMarkAsReadDeduplicatesIncomingAndNeverReadsOutgoingQueue() async {
        let repository = ChatRepositorySpy()
        let chatID = UUID()
        let incoming = makeMessage(chatID: chatID, text: "Входящее")
        let outgoing = makeMessage(chatID: chatID, authorID: SessionStore.Constants.currentUserID,
                                   text: "В очереди", status: .sending)
        repository.historyResult = [incoming, outgoing]
        let markExpectation = expectation(description: "incoming message marked as read")
        repository.onMarkMessage = { _ in markExpectation.fulfill() }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        let loaded = await waitUntil { viewModel.messages.count == 2 }
        XCTAssertTrue(loaded)
        viewModel.markAsRead(messageID: outgoing.id.messageID)
        viewModel.markAsRead(messageID: UUID())
        viewModel.markAsRead(messageID: incoming.id.messageID)
        viewModel.markAsRead(messageID: incoming.id.messageID)
        await fulfillment(of: [markExpectation], timeout: 1.0)

        XCTAssertEqual(repository.markedMessageIDs, [incoming.id.messageID])
        XCTAssertEqual(viewModel.messages.first(where: { $0.id == outgoing.id })?.status, .sending)
        viewModel.onDisappear()
    }

    func testFailedTextEnqueueKeepsDraftAndDoesNotRetryUnqueuedMessage() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        repository.sendMessageAsyncHandler = { _, _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)
        viewModel.inputText = "  Черновик\nещё строка "
        viewModel.sendMessage()
        XCTAssertTrue(viewModel.isSubmittingDraft)
        XCTAssertEqual(viewModel.inputText, "  Черновик\nещё строка ")
        let failed = await waitUntil { !viewModel.isSubmittingDraft }
        XCTAssertTrue(failed)
        XCTAssertEqual(viewModel.inputText, "  Черновик\nещё строка ")
        XCTAssertTrue(viewModel.messages.isEmpty)
        guard case .error? = viewModel.banner else { return XCTFail("Expected draft error") }
        viewModel.retryFailedMessages()
        await Task.yield()
        XCTAssertEqual(repository.retryCount, 0)

        repository.sendMessageAsyncHandler = { chatID, text, localID in
            self.makeMessage(chatID: chatID, messageID: localID!, localID: localID,
                             authorID: SessionStore.Constants.currentUserID, text: text, status: .sending)
        }
        viewModel.sendMessage()
        let sent = await waitUntil { !viewModel.isSubmittingDraft && viewModel.messages.count == 1 }
        XCTAssertTrue(sent)
        XCTAssertEqual(viewModel.messages.first?.text, "Черновик\nещё строка")
        XCTAssertEqual(viewModel.inputText, "")
        XCTAssertNil(viewModel.banner)
    }

    func testDoubleTapCannotQueueTwiceAndNewDraftIsNotCleared() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        var submitted: CheckedContinuation<Message, Never>?
        var capturedID: UUID?
        var requests = 0
        repository.sendMessageAsyncHandler = { _, _, localID in
            requests += 1
            capturedID = localID
            return await withCheckedContinuation { submitted = $0 }
        }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)
        viewModel.inputText = "Первый"
        viewModel.sendMessage()
        viewModel.sendMessage()
        let started = await waitUntil { submitted != nil }
        XCTAssertTrue(started)
        XCTAssertEqual(requests, 1)

        viewModel.inputText = "Следующий"
        submitted?.resume(returning: makeMessage(chatID: chatID, localID: capturedID,
            authorID: SessionStore.Constants.currentUserID, text: "Первый", status: .sending))
        let sent = await waitUntil { !viewModel.isSubmittingDraft }
        XCTAssertTrue(sent)
        XCTAssertEqual(viewModel.inputText, "Следующий")
        XCTAssertEqual(viewModel.messages.count, 1)
    }

    func testAcknowledgementBeforeEnqueueReturnIsNotRegressed() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        let (stream, events) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        var submitted: CheckedContinuation<Message, Never>?
        var pendingID: UUID?
        repository.sendMessageAsyncHandler = { _, _, localID in
            pendingID = localID
            return await withCheckedContinuation { submitted = $0 }
        }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)
        viewModel.onAppear()
        let observed = await waitUntil { repository.observedMessageChatIDs.count == 1 }
        XCTAssertTrue(observed)
        viewModel.inputText = "Быстро"
        viewModel.sendMessage()
        let started = await waitUntil { pendingID != nil }
        XCTAssertTrue(started)
        guard let localID = pendingID else { return XCTFail("missing ID") }
        let serverID = UUID()
        let confirmed = makeMessage(chatID: chatID, messageID: serverID, localID: localID,
                                    authorID: SessionStore.Constants.currentUserID, text: "Быстро", status: .sent)
        events.yield(confirmed)
        let delivered = await waitUntil { viewModel.messages.first?.status == .sent }
        XCTAssertTrue(delivered)
        submitted?.resume(returning: makeMessage(chatID: chatID, messageID: localID, localID: localID,
            authorID: SessionStore.Constants.currentUserID, text: "Быстро", status: .sending))
        let completed = await waitUntil { !viewModel.isSubmittingDraft }
        XCTAssertTrue(completed)
        XCTAssertEqual(viewModel.messages, [confirmed])
        viewModel.onDisappear()
        events.finish()
    }

    func testPhotoFailurePreservesCaptionAndImageCanSendWithoutCaption() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        repository.sendImageAsyncHandler = { _, _, _, _ in throw AppError.unknown }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        viewModel.inputText = "Подпись"
        let failed = await viewModel.sendImage(image)
        XCTAssertFalse(failed)
        XCTAssertEqual(viewModel.inputText, "Подпись")
        XCTAssertFalse(viewModel.isSendingMedia)
        viewModel.inputText = ""
        repository.sendImageAsyncHandler = { _, data, caption, localID in
            XCTAssertFalse(data.isEmpty)
            XCTAssertNil(caption)
            let localID = localID!
            return Message(id: .init(chatID: chatID, messageID: localID), localID: localID,
                           authorID: SessionStore.Constants.currentUserID, authorName: "Вы",
                           kind: .image, text: "", createdAt: Date(), status: .sending)
        }
        let sent = await viewModel.sendImage(image)
        XCTAssertTrue(sent)
        XCTAssertEqual(viewModel.messages.first?.kind, .image)
    }

    func testFailedAudioEnqueueCanRetryOriginalRecording() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        let recording = Data([1, 2, 3])
        repository.sendAudioAsyncHandler = { _, _, _ in throw AppError.unknown }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)
        viewModel.sendAudio(recording)
        let failed = await waitUntil { !viewModel.isSendingMedia }
        XCTAssertTrue(failed)
        XCTAssertEqual(viewModel.audioDraft, recording)
        XCTAssertTrue(viewModel.messages.isEmpty)
        repository.sendAudioAsyncHandler = { _, bytes, localID in
            XCTAssertEqual(bytes, recording)
            let localID = localID!
            return Message(id: .init(chatID: chatID, messageID: localID), localID: localID,
                           authorID: SessionStore.Constants.currentUserID, authorName: "Вы",
                           kind: .audio, text: "", createdAt: Date(), status: .sending)
        }
        viewModel.retryAudioDraft()
        let sent = await waitUntil { !viewModel.isSendingMedia }
        XCTAssertTrue(sent)
        XCTAssertNil(viewModel.audioDraft)
        XCTAssertEqual(viewModel.messages.first?.kind, .audio)
    }

    func testHistoryRetryReloadsHistoryWithoutRetryingPendingMessages() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        repository.cachedHistoryResult = []
        repository.loadHistoryAsyncHandler = { _, _, _ in throw AppError.unknown }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)
        viewModel.onAppear()
        let failed = await waitUntil {
            if case .historyError? = viewModel.banner { return !viewModel.isLoadingHistory }
            return false
        }
        XCTAssertTrue(failed)
        repository.loadHistoryAsyncHandler = { _, _, _ in [self.makeMessage(chatID: chatID, text: "Загружено")] }
        viewModel.retryHistory()
        viewModel.retryHistory()
        let loaded = await waitUntil { viewModel.messages.first?.text == "Загружено" && viewModel.banner == nil }
        XCTAssertTrue(loaded)
        XCTAssertEqual(repository.historyLoadCount, 2)
        XCTAssertEqual(repository.retryCount, 0)
        viewModel.onDisappear()
    }

    func testCancelledTypingDebounceNeverEmitsLateStart() async {
        let repository = ChatRepositorySpy()
        let viewModel = makeViewModel(chatID: UUID(), repository: repository)
        viewModel.handleInputChanged("Н")
        viewModel.handleInputChanged("")
        try? await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(repository.typingStates, [false])

        viewModel.handleInputChanged("Продолжение")
        let started = await waitUntil { repository.typingStates.last == true }
        XCTAssertTrue(started)
        viewModel.onDisappear()
        let stopped = await waitUntil { repository.typingStates.last == false }
        XCTAssertTrue(stopped)
        XCTAssertFalse(viewModel.isTyping)
        XCTAssertEqual(repository.typingStates, [false, true, false])
    }

    func testRealtimeMessageIsAddedWithoutReloadingHistory() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        let (stream, continuation) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { observedChatID in
            XCTAssertEqual(observedChatID, chatID)
            subscribed.fulfill()
        }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        let message = makeMessage(chatID: chatID, text: "Realtime")
        continuation.yield(message)

        let didReceiveMessage = await waitUntil { viewModel.messages.count == 1 }
        XCTAssertTrue(didReceiveMessage)
        XCTAssertEqual(viewModel.messages.first?.id, message.id)
        XCTAssertEqual(repository.historyLoadCount, 1)
        viewModel.onDisappear()
        continuation.finish()
    }

    func testDuplicateStableMessageIDDoesNotCreateDuplicate() async {
        let chatID = UUID()
        let serverID = UUID()
        let localID = UUID()
        let repository = ChatRepositorySpy()
        let (stream, continuation) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { _ in subscribed.fulfill() }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        continuation.yield(
            makeMessage(
                chatID: chatID,
                messageID: serverID,
                localID: localID,
                text: "First"
            )
        )
        continuation.yield(
            makeMessage(
                chatID: chatID,
                messageID: serverID,
                localID: localID,
                text: "Latest"
            )
        )

        let didUpsertLatestMessage = await waitUntil { viewModel.messages.first?.text == "Latest" }
        XCTAssertTrue(didUpsertLatestMessage)
        XCTAssertEqual(viewModel.messages.count, 1)
        viewModel.onDisappear()
        continuation.finish()
    }

    func testMessageFromAnotherChatIsIgnored() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        let (stream, continuation) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { _ in subscribed.fulfill() }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        continuation.yield(makeMessage(chatID: UUID(), text: "Wrong chat"))
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(viewModel.messages.isEmpty)
        viewModel.onDisappear()
        continuation.finish()
    }

    func testRealtimeEditAndDeleteUpdateExistingMessage() async {
        let chatID = UUID()
        let serverID = UUID()
        let localID = UUID()
        let original = makeMessage(
            chatID: chatID,
            messageID: serverID,
            localID: localID,
            text: "Original"
        )
        let repository = ChatRepositorySpy()
        repository.historyResult = [original]
        let (stream, continuation) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { _ in subscribed.fulfill() }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        let editedAt = Date()
        continuation.yield(
            makeMessage(
                chatID: chatID,
                messageID: serverID,
                localID: localID,
                text: "Edited",
                editedAt: editedAt
            )
        )
        let didApplyEdit = await waitUntil { viewModel.messages.first?.text == "Edited" }
        XCTAssertTrue(didApplyEdit)
        XCTAssertEqual(viewModel.messages.first?.editedAt, editedAt)

        let deletedAt = editedAt.addingTimeInterval(1)
        continuation.yield(
            makeMessage(
                chatID: chatID,
                messageID: serverID,
                localID: localID,
                text: "",
                editedAt: editedAt,
                deletedAt: deletedAt
            )
        )
        let didApplyDelete = await waitUntil { viewModel.messages.first?.deletedAt == deletedAt }
        XCTAssertTrue(didApplyDelete)
        XCTAssertEqual(viewModel.messages.count, 1)
        viewModel.onDisappear()
        continuation.finish()
    }

    func testOptimisticMessageIsReconciledWithServerIDAndMultilineInputClears() async {
        let chatID = UUID()
        let serverID = UUID()
        let repository = ChatRepositorySpy()
        let (stream, continuation) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { _ in subscribed.fulfill() }
        let sendInvoked = expectation(description: "send invoked")
        repository.onSendMessage = { _, _, _ in sendInvoked.fulfill() }
        repository.sendMessageHandler = { chatID, text, localID in
            let localID = localID ?? UUID()
            return self.makeMessage(
                chatID: chatID,
                messageID: localID,
                localID: localID,
                authorID: SessionStore.Constants.currentUserID,
                text: text,
                status: .sending
            )
        }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        viewModel.inputText = "line1\nline2"
        viewModel.sendMessage()
        await fulfillment(of: [sendInvoked], timeout: 1.0)
        let didAddOptimisticMessage = await waitUntil { viewModel.messages.first?.status == .sending }
        XCTAssertTrue(didAddOptimisticMessage)
        let localID = viewModel.messages[0].localID
        XCTAssertEqual(viewModel.inputText, "")

        continuation.yield(
            makeMessage(
                chatID: chatID,
                messageID: serverID,
                localID: localID,
                authorID: SessionStore.Constants.currentUserID,
                text: "line1\nline2",
                status: .sent
            )
        )

        let didReconcileServerID = await waitUntil { viewModel.messages.first?.id.messageID == serverID }
        XCTAssertTrue(didReconcileServerID)
        XCTAssertEqual(viewModel.messages.count, 1)
        XCTAssertEqual(viewModel.messages.first?.localID, localID)
        viewModel.onDisappear()
        continuation.finish()
    }

    func testOnAppearSubscribesOnceAndOnDisappearCancelsStream() async {
        let chatID = UUID()
        let repository = ChatRepositorySpy()
        let terminated = expectation(description: "chat message stream terminated")
        repository.observedMessages = AsyncStream { continuation in
            continuation.onTermination = { _ in terminated.fulfill() }
        }
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { _ in subscribed.fulfill() }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        XCTAssertEqual(repository.observedMessageChatIDs, [chatID])

        viewModel.onDisappear()
        await fulfillment(of: [terminated], timeout: 1.0)
    }

    func testLoadOlderMessagesUsesOldestStableIDAndMergesPage() async {
        let chatID = UUID()
        let start = Date(timeIntervalSince1970: 10_000)
        let initial = (0 ..< 100).map { offset in
            makeMessage(
                chatID: chatID,
                text: "Message \(offset)",
                createdAt: start.addingTimeInterval(TimeInterval(offset))
            )
        }
        let older = makeMessage(
            chatID: chatID,
            text: "Older",
            createdAt: start.addingTimeInterval(-1)
        )
        let repository = ChatRepositorySpy()
        repository.historyResult = initial
        repository.loadHistoryHandler = { _, _, before in
            before == nil ? initial : [older]
        }
        let (stream, continuation) = AsyncStream<Message>.makeStream()
        repository.observedMessages = stream
        let subscribed = expectation(description: "chat message stream subscribed")
        repository.onObserveMessages = { _ in subscribed.fulfill() }
        let viewModel = makeViewModel(chatID: chatID, repository: repository)

        viewModel.onAppear()
        await fulfillment(of: [subscribed], timeout: 1.0)
        XCTAssertTrue(viewModel.hasMoreHistory)
        let oldestID = try? XCTUnwrap(viewModel.messages.first?.id.messageID)

        viewModel.loadOlderMessages()
        let didLoadOlderPage = await waitUntil { repository.historyLoadCount == 2 }
        let didMergeOlderPage = await waitUntil { viewModel.messages.first?.id == older.id }
        XCTAssertTrue(didLoadOlderPage)
        XCTAssertTrue(didMergeOlderPage)
        XCTAssertEqual(repository.historyRequests.last?.before, oldestID)
        XCTAssertFalse(viewModel.hasMoreHistory)
        viewModel.onDisappear()
        continuation.finish()
    }

    private func makeOutgoingMessage(status: MessageStatus, text: String) -> Message {
        let chatID = UUID()
        let localID = UUID()
        return Message(
            id: Message.Identifier(chatID: chatID, messageID: localID),
            localID: localID,
            authorID: SessionStore.Constants.currentUserID,
            authorName: SessionStore.Constants.currentUserDisplayName,
            kind: .text,
            text: text,
            createdAt: Date(),
            status: status
        )
    }

    private func makeViewModel(
        chatID: UUID,
        repository: ChatRepositorySpy,
        reachability: ReachabilityService = ReachabilityServiceStub(isReachable: true)
    ) -> ChatViewModel {
        ChatViewModel(
            chatID: chatID,
            title: "Test Chat",
            observeMessages: ObserveChatMessagesUseCase(repository: repository),
            loadHistory: LoadChatHistoryUseCase(repository: repository),
            sendMessage: SendMessageUseCase(repository: repository),
            sendImageMessage: SendImageMessageUseCase(repository: repository),
            sendAudioMessage: SendAudioMessageUseCase(repository: repository),
            editMessage: EditMessageUseCase(repository: repository),
            deleteMessage: DeleteMessageUseCase(repository: repository),
            setTyping: SetTypingUseCase(repository: repository),
            retryPending: RetryPendingMessagesUseCase(repository: repository),
            markStatus: MarkMessageStatusUseCase(repository: repository),
            analytics: AnalyticsServiceSpy(),
            reachability: reachability
        )
    }

    private func makeMessage(
        chatID: UUID,
        messageID: UUID = UUID(),
        localID: UUID? = nil,
        authorID: UUID = UUID(),
        text: String,
        createdAt: Date = Date(),
        status: MessageStatus = .delivered,
        editedAt: Date? = nil,
        deletedAt: Date? = nil
    ) -> Message {
        Message(
            id: Message.Identifier(chatID: chatID, messageID: messageID),
            localID: localID ?? messageID,
            authorID: authorID,
            authorName: "Анна",
            kind: .text,
            text: text,
            createdAt: createdAt,
            status: status,
            editedAt: editedAt,
            deletedAt: deletedAt
        )
    }

    private func waitUntil(
        timeout: TimeInterval = 1,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }
}
