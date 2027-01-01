import Foundation
import UIKit

@MainActor
public final class ChatViewModel: ObservableObject {
    public enum Banner: Identifiable {
        case error(String)
        case historyError
        case olderHistoryError
        case deliveryError
        case offline

        public var id: String {
            switch self {
            case .error(let message):
                return "error_\(message)"
            case .historyError:
                return "history_error"
            case .olderHistoryError:
                return "older_history_error"
            case .deliveryError:
                return "delivery_error"
            case .offline:
                return "offline"
            }
        }
    }

    @Published public private(set) var title: String
    @Published public private(set) var messages: [Message] = []
    @Published public var inputText: String = ""
    @Published public var isTyping = false
    @Published public private(set) var isSendingMedia = false
    @Published public private(set) var isSubmittingDraft = false
    @Published public private(set) var isRetryingDelivery = false
    @Published public private(set) var audioDraft: Data?
    @Published public private(set) var isSavingEdit = false
    @Published public private(set) var editError: String?
    @Published public private(set) var isNetworkReachable = true
    @Published public var banner: Banner?
    @Published public var isLoadingHistory = true
    @Published public private(set) var isLoadingOlderHistory = false
    @Published public private(set) var hasMoreHistory = true
    @Published public var activeEditMessage: Message?

    private let chatID: UUID
    private let observeMessages: ObserveChatMessagesUseCase
    private let loadHistory: LoadChatHistoryUseCase
    private let sendMessageUseCase: SendMessageUseCase
    private let sendImageMessageUseCase: SendImageMessageUseCase
    private let sendAudioMessageUseCase: SendAudioMessageUseCase?
    private let editMessageUseCase: EditMessageUseCase
    private let deleteMessageUseCase: DeleteMessageUseCase
    private let setTypingUseCase: SetTypingUseCase
    private let retryPending: RetryPendingMessagesUseCase
    private let markStatus: MarkMessageStatusUseCase
    private let analytics: AnalyticsService
    private let reachability: ReachabilityService

    private var observeTask: Task<Void, Never>?
    private var olderHistoryTask: Task<Void, Never>?
    private var historyRetryTask: Task<Void, Never>?
    private var historyRequestID: UUID?
    private var olderHistoryRequestID: UUID?
    private var typingTask: Task<Void, Never>?
    private var reachabilityTask: Task<Void, Never>?
    private var messageIndexByID: [UUID: Int] = [:]
    private var messageIndexByLocalID: [UUID: Int] = [:]
    private var failedOutgoingMessageIDs: Set<UUID> = []
    private var lastMarkedReadMessageID: UUID?
    init(
        chatID: UUID,
        title: String,
        observeMessages: ObserveChatMessagesUseCase,
        loadHistory: LoadChatHistoryUseCase,
        sendMessage: SendMessageUseCase,
        sendImageMessage: SendImageMessageUseCase,
        sendAudioMessage: SendAudioMessageUseCase? = nil,
        editMessage: EditMessageUseCase,
        deleteMessage: DeleteMessageUseCase,
        setTyping: SetTypingUseCase,
        retryPending: RetryPendingMessagesUseCase,
        markStatus: MarkMessageStatusUseCase,
        analytics: AnalyticsService,
        reachability: ReachabilityService
    ) {
        self.chatID = chatID
        self.title = title
        self.observeMessages = observeMessages
        self.loadHistory = loadHistory
        self.sendMessageUseCase = sendMessage
        self.sendImageMessageUseCase = sendImageMessage
        self.sendAudioMessageUseCase = sendAudioMessage
        self.editMessageUseCase = editMessage
        self.deleteMessageUseCase = deleteMessage
        self.setTypingUseCase = setTyping
        self.retryPending = retryPending
        self.markStatus = markStatus
        self.analytics = analytics
        self.reachability = reachability
    }

    deinit {
        observeTask?.cancel()
        olderHistoryTask?.cancel()
        historyRetryTask?.cancel()
        typingTask?.cancel()
        reachabilityTask?.cancel()
    }

    public func onAppear() {
        guard observeTask == nil else { return }
        observeTask = Task { [weak self] in
            guard let self else { return }
            await loadInitialHistory()
            guard !Task.isCancelled else { return }
            await bindMessages()
        }
        if reachabilityTask == nil {
            reachabilityTask = Task { [weak self] in
                await self?.observeReachability()
            }
        }
    }

    public func onDisappear() {
        observeTask?.cancel()
        observeTask = nil
        olderHistoryTask?.cancel()
        olderHistoryTask = nil
        olderHistoryRequestID = nil
        historyRetryTask?.cancel()
        historyRetryTask = nil
        historyRequestID = nil
        isLoadingOlderHistory = false
        isLoadingHistory = false
        stopTyping()
        reachabilityTask?.cancel()
        reachabilityTask = nil
    }

    /// A draft is not consumed until the repository has durably inserted it in the outbox.
    /// Restrict overlapping submissions until this (usually local) operation completes.
    public func sendMessage() {
        guard !isSubmittingDraft, !isSendingMedia, audioDraft == nil else { return }
        let draft = inputText
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard trimmed.utf16.count <= 4_000 else {
            banner = .error("Максимальная длина сообщения — 4000 символов")
            return
        }
        if case .error = banner { banner = nil }
        isSubmittingDraft = true

        Task {
            defer { isSubmittingDraft = false }
            do {
                let message = try await sendMessageUseCase(chatID: chatID, text: trimmed, localID: UUID())
                consumeDraft(ifUnchanged: draft)
                acceptQueuedMessage(message)
                updateBannerState()
            } catch {
                banner = .error("Не удалось поставить сообщение в очередь. Текст остался в поле ввода.")
                analytics.track(error: error, context: "send_message")
            }
        }
    }

    public func retryFailedMessages() {
        guard !isRetryingDelivery, !failedOutgoingMessageIDs.isEmpty else { return }
        isRetryingDelivery = true
        Task {
            defer {
                isRetryingDelivery = false
                updateBannerState()
            }
            await retryPending(chatID: chatID)
        }
    }

    public func retryHistory() {
        guard historyRequestID == nil, historyRetryTask == nil else { return }
        historyRetryTask = Task { [weak self] in
            await self?.loadInitialHistory()
        }
    }

    public func dismissBanner() {
        banner = nil
        updateBannerState()
    }

    public func loadOlderMessages() {
        guard !isLoadingHistory,
              historyRequestID == nil,
              !isLoadingOlderHistory,
              hasMoreHistory,
              let oldestMessageID = messages.first?.id.messageID else {
            return
        }

        isLoadingOlderHistory = true
        let requestID = UUID()
        olderHistoryRequestID = requestID
        olderHistoryTask = Task { [weak self] in
            await self?.loadOlderMessages(before: oldestMessageID, requestID: requestID)
        }
    }

    public func handleInputChanged(_ text: String) {
        let shouldReportTyping = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard shouldReportTyping != isTyping else { return }
        isTyping = shouldReportTyping
        scheduleTypingUpdate(isTyping: shouldReportTyping)
    }

    /// Return success only once the selected photo and its caption are durably queued.
    /// The view keeps its attachment preview when this fails.
    @discardableResult
    public func sendImage(_ image: UIImage) async -> Bool {
        guard !isSendingMedia, !isSubmittingDraft, audioDraft == nil else { return false }
        let draft = inputText
        let caption = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard caption.utf16.count <= 4_000 else {
            banner = .error("Максимальная длина подписи — 4000 символов")
            return false
        }
        guard let prepared = image.preparedForUpload() else {
            banner = .error("Не удалось обработать изображение")
            return false
        }
        if case .error = banner { banner = nil }
        isSendingMedia = true
        defer { isSendingMedia = false }
        do {
            let message = try await sendImageMessageUseCase(
                chatID: chatID,
                imageData: prepared.data,
                caption: caption.isEmpty ? nil : caption,
                localID: UUID()
            )
            consumeDraft(ifUnchanged: draft)
            acceptQueuedMessage(message)
            updateBannerState()
            return true
        } catch {
            banner = .error("Фото не поставлено в очередь. Повторите отправку.")
            analytics.track(error: error, context: "send_image")
            return false
        }
    }

    public func sendAudio(_ data: Data) {
        guard !isSendingMedia, !isSubmittingDraft, audioDraft == nil else { return }
        guard !data.isEmpty else {
            banner = .error("Запись голосового сообщения пуста")
            return
        }
        guard data.count <= 20_000_000 else {
            banner = .error("Голосовое сообщение превышает 20 МБ")
            return
        }
        audioDraft = data
        retryAudioDraft()
    }

    public func discardAudioDraft() {
        guard !isSendingMedia else { return }
        audioDraft = nil
    }

    public func retryAudioDraft() {
        guard !isSendingMedia, !isSubmittingDraft, let data = audioDraft else { return }
        guard let sendAudioMessageUseCase else {
            banner = .error("Отправка голосовых сообщений недоступна")
            return
        }

        if case .error = banner { banner = nil }
        isSendingMedia = true
        Task {
            defer { isSendingMedia = false }
            do {
                let message = try await sendAudioMessageUseCase(
                    chatID: chatID,
                    audioData: data,
                    localID: UUID()
                )
                audioDraft = nil
                acceptQueuedMessage(message)
                updateBannerState()
            } catch {
                banner = .error("Голосовое сообщение не поставлено в очередь. Запись осталась в этом чате. Повторите отправку, не закрывая экран.")
                analytics.track(error: error, context: "send_audio")
            }
        }
    }

    private func consumeDraft(ifUnchanged draft: String) {
        guard inputText == draft else { return }
        inputText = ""
        stopTyping()
    }

    private func acceptQueuedMessage(_ message: Message) {
        // A fast socket acknowledgement or failure can reach the observable store
        // before the original enqueue call resumes. Never replace it with .sending.
        if let index = existingIndex(for: message),
           message.status == .sending,
           messages[index].status != .sending {
            return
        }
        upsert(message: message)
    }

    public func markAsRead(messageID: UUID) {
        // Read receipts are only for incoming messages. Marking an optimistic
        // outgoing row as read removes it from the persisted pending queue.
        guard lastMarkedReadMessageID != messageID,
              let index = messageIndexByID[messageID],
              !messages[index].isOutgoing,
              reachability.isReachable else { return }
        lastMarkedReadMessageID = messageID
        Task {
            do {
                try await markStatus(chatID: chatID, messageID: messageID, status: .read)
            } catch {
                if lastMarkedReadMessageID == messageID {
                    lastMarkedReadMessageID = nil
                }
            }
        }
    }

    public func beginEditing(_ message: Message) {
        guard message.isOutgoing, message.kind == .text, message.deletedAt == nil,
              message.status != .sending, message.status != .failed else { return }
        editError = nil
        activeEditMessage = message
    }

    public func cancelEditing() {
        guard !isSavingEdit else { return }
        editError = nil
        activeEditMessage = nil
    }

    public func saveEdit(text: String) {
        guard !isSavingEdit, let activeEditMessage else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            editError = "Сообщение не может быть пустым."
            return
        }

        guard trimmed.utf16.count <= 4_000 else {
            editError = "Максимальная длина сообщения — 4000 символов"
            return
        }
        editError = nil
        isSavingEdit = true
        Task {
            defer { isSavingEdit = false }
            do {
                let updated = try await editMessageUseCase(
                    chatID: chatID,
                    messageID: activeEditMessage.id.messageID,
                    text: trimmed
                )
                await MainActor.run {
                    upsert(message: updated)
                    if self.activeEditMessage?.id == activeEditMessage.id {
                        self.activeEditMessage = nil
                    }
                }
            } catch {
                await MainActor.run {
                    editError = "Не удалось изменить сообщение. Попробуйте снова."
                }
                analytics.track(error: error, context: "edit_message")
            }
        }
    }

    public func deleteMessage(_ message: Message) {
        guard message.isOutgoing, message.deletedAt == nil,
              message.status != .sending, message.status != .failed else { return }

        Task {
            do {
                let deleted = try await deleteMessageUseCase(
                    chatID: chatID,
                    messageID: message.id.messageID
                )
                await MainActor.run {
                    upsert(message: deleted)
                }
            } catch {
                await MainActor.run {
                    banner = .error("Не удалось удалить сообщение.")
                }
                analytics.track(error: error, context: "delete_message")
            }
        }
    }

    private func loadInitialHistory() async {
        guard historyRequestID == nil, !Task.isCancelled else { return }
        let requestID = UUID()
        historyRequestID = requestID
        defer {
            if historyRequestID == requestID {
                historyRequestID = nil
                historyRetryTask = nil
                isLoadingHistory = false
            }
        }

        let pageSize = 100
        isLoadingHistory = messages.isEmpty
        let cachedHistory = await loadHistory.cached(chatID: chatID, limit: pageSize, before: nil)
        guard !Task.isCancelled, historyRequestID == requestID else { return }
        if !cachedHistory.isEmpty {
            merge(messages: cachedHistory)
            hasMoreHistory = cachedHistory.count >= pageSize
            isLoadingHistory = false
        }

        do {
            let history = try await loadHistory(chatID: chatID, limit: pageSize, before: nil)
            guard !Task.isCancelled, historyRequestID == requestID else { return }
            merge(messages: history)
            hasMoreHistory = history.count >= pageSize
            if case .historyError = banner { banner = nil }
            updateBannerState()
        } catch {
            guard !Task.isCancelled, historyRequestID == requestID else { return }
            banner = .historyError
            analytics.track(error: error, context: "load_history")
        }
    }

    private func loadOlderMessages(before messageID: UUID, requestID: UUID) async {
        defer {
            if olderHistoryRequestID == requestID {
                isLoadingOlderHistory = false
                olderHistoryTask = nil
                olderHistoryRequestID = nil
            }
        }

        let pageSize = 100
        do {
            let olderMessages = try await loadHistory(
                chatID: chatID,
                limit: pageSize,
                before: messageID
            )
            guard !Task.isCancelled, olderHistoryRequestID == requestID else { return }
            merge(messages: olderMessages)
            hasMoreHistory = olderMessages.count >= pageSize
            if case .olderHistoryError = banner { banner = nil }
            updateBannerState()
        } catch {
            guard !Task.isCancelled, olderHistoryRequestID == requestID else { return }
            banner = .olderHistoryError
            analytics.track(error: error, context: "load_older_messages")
        }
    }

    private func bindMessages() async {
        let stream = await observeMessages(chatID: chatID)
        for await message in stream {
            guard !Task.isCancelled else { return }
            guard message.id.chatID == chatID else { continue }
            upsert(message: message)
            updateBannerState()
        }
    }

    private func stopTyping() {
        isTyping = false
        scheduleTypingUpdate(isTyping: false)
    }

    private func scheduleTypingUpdate(isTyping: Bool) {
        let previous = typingTask
        previous?.cancel()
        typingTask = Task { [chatID, setTypingUseCase] in
            if isTyping {
                // A cancelled debounce must not emit a late "started" event.
                do { try await Task.sleep(nanoseconds: 250_000_000) }
                catch { return }
            }
            // Serialize starts/stops, including when a previous network send is in flight.
            await previous?.value
            if isTyping, Task.isCancelled { return }
            await setTypingUseCase(chatID: chatID, isTyping: isTyping)
        }
    }

    private func upsert(message: Message) {
        if let index = existingIndex(for: message) {
            let previous = messages[index]
            messages[index] = message
            failedOutgoingMessageIDs.remove(previous.localID)
            updateFailedMessageIndex(with: message)

            messageIndexByID[previous.id.messageID] = nil
            messageIndexByLocalID[previous.localID] = nil
            if previous.createdAt == message.createdAt,
               previous.id.messageID == message.id.messageID {
                messageIndexByID[message.id.messageID] = index
                messageIndexByLocalID[message.localID] = index
            } else {
                messages.sort(by: Self.sortMessages)
                rebuildMessageIndices()
            }
        } else if let lastMessage = messages.last,
                  Self.sortMessages(lhs: lastMessage, rhs: message) {
            messages.append(message)
            let index = messages.index(before: messages.endIndex)
            messageIndexByID[message.id.messageID] = index
            messageIndexByLocalID[message.localID] = index
            updateFailedMessageIndex(with: message)
        } else {
            messages.insert(message, at: insertionIndex(for: message))
            rebuildMessageIndices()
        }
    }

    private func merge(messages newMessages: [Message]) {
        for message in newMessages {
            if let index = existingIndex(for: message) {
                let previous = messages[index]
                messageIndexByID[previous.id.messageID] = nil
                messageIndexByLocalID[previous.localID] = nil
                messages[index] = message
                messageIndexByID[message.id.messageID] = index
                messageIndexByLocalID[message.localID] = index
            } else {
                let index = messages.endIndex
                messages.append(message)
                messageIndexByID[message.id.messageID] = index
                messageIndexByLocalID[message.localID] = index
            }
        }
        messages.sort(by: Self.sortMessages)
        rebuildMessageIndices()
    }

    private func existingIndex(for message: Message) -> Int? {
        messageIndexByID[message.id.messageID] ??
        messageIndexByLocalID[message.localID]
    }

    private func insertionIndex(for message: Message) -> Int {
        var lowerBound = messages.startIndex
        var upperBound = messages.endIndex
        while lowerBound < upperBound {
            let middle = lowerBound + (upperBound - lowerBound) / 2
            if Self.sortMessages(lhs: messages[middle], rhs: message) {
                lowerBound = middle + 1
            } else {
                upperBound = middle
            }
        }
        return lowerBound
    }

    private func rebuildMessageIndices() {
        messageIndexByID.removeAll(keepingCapacity: true)
        messageIndexByLocalID.removeAll(keepingCapacity: true)
        failedOutgoingMessageIDs.removeAll(keepingCapacity: true)
        for (index, message) in messages.enumerated() {
            messageIndexByID[message.id.messageID] = index
            messageIndexByLocalID[message.localID] = index
            updateFailedMessageIndex(with: message)
        }
    }

    private func updateFailedMessageIndex(with message: Message) {
        if message.isOutgoing && message.status == .failed {
            failedOutgoingMessageIDs.insert(message.localID)
        } else {
            failedOutgoingMessageIDs.remove(message.localID)
        }
    }

    private static func sortMessages(lhs: Message, rhs: Message) -> Bool {
        if lhs.createdAt == rhs.createdAt {
            return lhs.id.messageID.uuidString < rhs.id.messageID.uuidString
        }
        return lhs.createdAt < rhs.createdAt
    }

    private func observeReachability() async {
        isNetworkReachable = reachability.isReachable
        await MainActor.run {
            updateBannerState()
        }
        for await reachable in reachability.observe() {
            await MainActor.run {
                isNetworkReachable = reachable
                updateBannerState()
            }
        }
    }

    private func updateBannerState() {
        // Do not discard unrelated validation/history errors on every socket or
        // connectivity event. Only automatically managed banners are replaced.
        switch banner {
        case .error, .historyError, .olderHistoryError:
            return
        case .deliveryError, .offline, nil:
            break
        }
        if !failedOutgoingMessageIDs.isEmpty {
            banner = .deliveryError
        } else if !isNetworkReachable {
            banner = .offline
        } else {
            banner = nil
        }
    }

}

private struct PreparedUpload {
    let data: Data
}

private extension UIImage {
    func preparedForUpload() -> PreparedUpload? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let target = CGSize(width: 1600, height: 1600)
        let scale = min(target.width / size.width, target.height / size.height, 1)
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        let image = renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }

        guard let data = image.jpegData(compressionQuality: 0.78) else { return nil }
        return PreparedUpload(data: data)
    }
}
