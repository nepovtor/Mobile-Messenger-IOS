import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

@MainActor
struct DialogueView: View {
    let chat: ChatListItem
    @ObservedObject private var container: AppContainer
    init(chat: ChatListItem) { self.init(chat: chat, container: .shared) }
    init(chat: ChatListItem, container: AppContainer) { self.chat = chat; self.container = container }
    var body: some View { MatrixChatEntryView(container: container, initialChat: chat) }
}

@MainActor
struct LegacyDialogueView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    let chat: ChatListItem

    @StateObject private var viewModel: ChatViewModel
    @StateObject private var voiceRecorder = VoiceMessageRecorder()
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var preparedImage: UIImage?
    @State private var editDraft = ""
    @State private var pendingDeleteMessage: Message?
    @State private var isNearBottom = true
    @State private var hasNewMessagesBelow = false
    @State private var olderHistoryAnchorID: UUID?
    @State private var hasPerformedInitialScroll = false
    @State private var composerTextHeight: CGFloat = 36

    @MainActor
    init(chat: ChatListItem) {
        self.init(chat: chat, container: .shared)
    }

    @MainActor
    init(chat: ChatListItem, container: AppContainer) {
        self.chat = chat
        _viewModel = StateObject(wrappedValue: container.makeChatViewModel(chatID: chat.id, title: chat.title))
    }

    var body: some View {
        let dayStarts = dayDividerIDs
        return ZStack {
            ChatWallpaper(isHighContrastDarkActive: isHighContrastDarkActive)

            GeometryReader { viewport in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if viewModel.isLoadingHistory {
                                ForEach(0..<5, id: \.self) { index in
                                    MessageSkeletonBubble(isOutgoing: index.isMultiple(of: 2))
                                }
                            } else {
                                if viewModel.messages.isEmpty && viewModel.banner == nil {
                                    ContentUnavailableView(
                                        "Начните разговор",
                                        systemImage: "bubble.left.and.bubble.right",
                                        description: Text("Пока в этом чате нет сообщений.")
                                    )
                                    .padding(.vertical, 36)
                                }
                                if viewModel.hasMoreHistory, let firstMessage = viewModel.messages.first {
                                    Group {
                                        if viewModel.isLoadingOlderHistory {
                                            ProgressView()
                                                .controlSize(.small)
                                        } else {
                                            Color.clear
                                        }
                                    }
                                        .frame(height: 28)
                                        .frame(maxWidth: .infinity)
                                        .onAppear {
                                            loadOlderMessages(preserving: firstMessage.localID)
                                        }
                                        .accessibilityLabel("Загрузка предыдущих сообщений")
                                }

                                ForEach(viewModel.messages, id: \.localID) { message in
                                    if dayStarts.contains(message.localID) {
                                        dateDivider(for: message.createdAt)
                                    }
                                    MessageBubbleView(message: message, isGroup: chat.isGroup)
                                        .contextMenu {
                                            if message.isOutgoing && message.deletedAt == nil &&
                                                message.status != .sending && message.status != .failed {
                                                if message.kind == .text {
                                                    Button("Изменить") {
                                                        editDraft = message.text
                                                        viewModel.beginEditing(message)
                                                    }
                                                }

                                                Button("Удалить", role: .destructive) {
                                                    pendingDeleteMessage = message
                                                }
                                            }
                                        }
                                        .id(message.localID)
                                        .onAppear {
                                            if message == viewModel.messages.last(where: { !$0.isOutgoing }) {
                                                viewModel.markAsRead(messageID: message.id.messageID)
                                            }
                                        }
                                }
                            }

                            Color.clear
                                .frame(height: 1)
                                .id(ChatScrollTarget.bottom)
                                .background {
                                    GeometryReader { bottomMarker in
                                        Color.clear.preference(
                                            key: ChatBottomOffsetPreferenceKey.self,
                                            value: bottomMarker.frame(in: .named(ChatScrollSpace.name)).maxY
                                        )
                                    }
                                }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 14)
                        .padding(.bottom, 12)
                    }
                    .coordinateSpace(name: ChatScrollSpace.name)
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .onPreferenceChange(ChatBottomOffsetPreferenceKey.self) { bottomOffset in
                        updateBottomProximity(
                            bottomOffset: bottomOffset,
                            viewportHeight: viewport.size.height
                        )
                    }
                    .onAppear {
                        scrollToBottom(using: proxy, animated: false)
                    }
                    .onChange(of: viewModel.messages.last?.localID) { previousID, newID in
                        handleLastMessageChange(
                            previousID: previousID,
                            newID: newID,
                            using: proxy
                        )
                    }
                    .onChange(of: viewModel.isNetworkReachable) { _, reachable in
                        if reachable, isNearBottom, let last = viewModel.messages.last(where: { !$0.isOutgoing }) {
                            viewModel.markAsRead(messageID: last.id.messageID)
                        }
                    }
                    .onChange(of: viewModel.isLoadingOlderHistory) { wasLoading, isLoading in
                        guard wasLoading, !isLoading, let anchorID = olderHistoryAnchorID else { return }
                        olderHistoryAnchorID = nil
                        restoreScrollPosition(to: anchorID, using: proxy)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if hasNewMessagesBelow {
                            Button {
                                hasNewMessagesBelow = false
                                scrollToBottom(using: proxy, animated: true)
                            } label: {
                                Label("Новые сообщения", systemImage: "arrow.down")
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .foregroundStyle(AppTheme.onAction)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(AppTheme.primary)
                                    )
                            }
                            .buttonStyle(.plain)
                            .padding(12)
                            .accessibilityIdentifier("newMessagesButton")
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            messageInput
        }
        .overlay(alignment: .top) {
            if let banner = viewModel.banner {
                bannerView(for: banner)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                ChatHeaderView(chat: chat)
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                NetworkStatusIndicator(isOnline: viewModel.isNetworkReachable)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { viewModel.onAppear() }
        .onDisappear {
            voiceRecorder.cancel()
            viewModel.onDisappear()
        }
        .task(id: selectedPhotoItem) {
            guard let selectedPhotoItem else { return }

            do {
                let data = try await selectedPhotoItem.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                guard let data, let image = UIImage(data: data) else {
                    viewModel.banner = .error("Не удалось подготовить фотографию")
                    self.selectedPhotoItem = nil
                    return
                }

                preparedImage = image
                self.selectedPhotoItem = nil
            } catch {
                guard !Task.isCancelled else { return }
                viewModel.banner = .error("Не удалось подготовить фотографию")
                self.selectedPhotoItem = nil
            }
        }
        .sheet(item: $viewModel.activeEditMessage) { message in
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Изменить сообщение")
                        .font(.headline)

                    TextEditor(text: $editDraft)
                        .frame(minHeight: 140)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemBackground))
                        )

                    Text("Можно изменить только своё текстовое сообщение.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if editDraft.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > 4_000 {
                        Text("Максимальная длина сообщения — 4000 символов")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    if let message = viewModel.editError {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Spacer()
                }
                .padding(20)
                .navigationTitle("Редактирование")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") {
                            viewModel.cancelEditing()
                        }
                        .disabled(viewModel.isSavingEdit)
                    }

                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") {
                            viewModel.saveEdit(text: editDraft)
                        }
                        .disabled(viewModel.isSavingEdit ||
                                  editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                  editDraft.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > 4_000)
                    }
                }
                .onAppear {
                    editDraft = message.text
                }
            }
            .interactiveDismissDisabled(viewModel.isSavingEdit)
        }
        .alert("Удалить сообщение?", isPresented: Binding(
            get: { pendingDeleteMessage != nil },
            set: { isPresented in
                if !isPresented {
                    pendingDeleteMessage = nil
                }
            }
        )) {
            Button("Отмена", role: .cancel) {
                pendingDeleteMessage = nil
            }
            Button("Удалить", role: .destructive) {
                if let pendingDeleteMessage {
                    viewModel.deleteMessage(pendingDeleteMessage)
                }
                pendingDeleteMessage = nil
            }
        } message: {
            Text("Сообщение будет заменено на пометку об удалении.")
        }
    }

    @MainActor
    private var messageInput: some View {
        let isSendingMedia = viewModel.isSendingMedia
        let isBusy = isSendingMedia || viewModel.isSubmittingDraft || selectedPhotoItem != nil ||
            voiceRecorder.isRequestingPermission
        let hasAttachment = preparedImage != nil || viewModel.audioDraft != nil
        let hasText = !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let useHighContrast = isHighContrastDarkActive
        let mediaInnerDarkness = useHighContrast ? 0.10 : 0.03
        let toolbarBackground = toolbarBackgroundColor
        return VStack(alignment: .leading, spacing: 8) {
            if let preparedImage {
                HStack(spacing: 12) {
                    Image(uiImage: preparedImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Фото")
                            .font(.subheadline.weight(.semibold))
                        Text("Добавьте подпись или отправьте без текста")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        self.preparedImage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .disabled(isBusy)
                    .accessibilityLabel("Удалить фото из черновика")
                }
                .padding(10)
                .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
            } else if viewModel.audioDraft != nil {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .accessibilityHidden(true)
                    Text("Голосовое сообщение")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        viewModel.discardAudioDraft()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .disabled(isBusy)
                    .accessibilityLabel("Удалить голосовую запись из черновика")
                }
                .padding(10)
                .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
            }

            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    ZStack {
                        if isSendingMedia || selectedPhotoItem != nil {
                            ProgressView()
                                .progressViewStyle(.circular)
                        } else {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AppTheme.primary.opacity(0.9))
                        }
                    }
                    .frame(width: 44, height: 44)
                    .liquidGlassCircle(
                        tint: Color.white,
                        secondaryTint: AppTheme.aqua,
                        innerDarkness: mediaInnerDarkness
                    )
                }
                .disabled(isBusy || voiceRecorder.isRecording || viewModel.audioDraft != nil)
                .accessibilityLabel("Добавить фото")

                HStack(alignment: .bottom, spacing: 10) {
                    if voiceRecorder.isRecording {
                        Button(role: .destructive) {
                            voiceRecorder.cancel()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Отменить запись")

                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 9, height: 9)
                            Text(voiceRecorder.formattedDuration)
                                .font(.system(.body, design: .monospaced).weight(.semibold))
                            Text("Запись")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                        }

                        Button {
                            voiceRecorder.finish()
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(AppTheme.onAction)
                                .frame(width: 44, height: 44)
                                .liquidGlassCircle(
                                    tint: AppTheme.primary,
                                    secondaryTint: AppTheme.aqua,
                                    innerDarkness: 0.54
                                )
                        }
                        .accessibilityLabel("Отправить голосовое сообщение")
                    } else {
                        ZStack(alignment: .topLeading) {
                            if !hasText {
                                Text(preparedImage == nil ? "Сообщение" : "Подпись к фото")
                                    .foregroundStyle(AppTheme.muted)
                                    .accessibilityHidden(true)
                                    .padding(.top, 10)
                                    .padding(.leading, 6)
                            }
                            TextEditor(text: $viewModel.inputText)
                                .accessibilityLabel(preparedImage == nil ? "Сообщение" : "Подпись к фото")
                                .disabled(isBusy || viewModel.audioDraft != nil)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 44, maxHeight: 120)
                                .padding(.horizontal, 2)
                                .onChange(of: viewModel.inputText) {
                                    viewModel.handleInputChanged(viewModel.inputText)
                                }
                                .onTapGesture {
                                    if let last = viewModel.messages.last(where: { !$0.isOutgoing }) {
                                        viewModel.markAsRead(messageID: last.id.messageID)
                                    }
                                }
                        }

                        if hasText || hasAttachment {
                            Button(action: sendDraft) {
                                Image(systemName: "paperplane.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(AppTheme.onAction)
                                    .frame(width: 44, height: 44)
                                    .liquidGlassCircle(
                                        tint: AppTheme.primary,
                                        secondaryTint: AppTheme.aqua,
                                        innerDarkness: 0.54
                                    )
                            }
                            .disabled(isBusy)
                            .opacity(isBusy ? 0.55 : 1)
                            .accessibilityLabel(preparedImage != nil ? "Отправить фото" :
                                                viewModel.audioDraft != nil ? "Повторить отправку голосового сообщения" : "Отправить сообщение")
                        } else {
                            Button {
                                voiceRecorder.start(
                                    onFinish: { data in viewModel.sendAudio(data) },
                                    onError: { message in viewModel.banner = .error(message) }
                                )
                            } label: {
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(AppTheme.onAction)
                                    .frame(width: 44, height: 44)
                                    .liquidGlassCircle(
                                        tint: AppTheme.primary,
                                        secondaryTint: AppTheme.aqua,
                                        innerDarkness: 0.54
                                    )
                            }
                            .disabled(isBusy)
                            .opacity(isBusy ? 0.55 : 1)
                            .accessibilityLabel("Записать голосовое сообщение")
                        }
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 5)
                .padding(.vertical, 4)
                .background(AppTheme.control, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(isHighContrastDarkActive ? AppTheme.text : AppTheme.controlBorder, lineWidth: 1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(
            Rectangle()
                .fill(toolbarBackground)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(toolbarDividerColor)
                        .frame(height: 1)
                }
        )
    }

    private func sendDraft() {
        guard selectedPhotoItem == nil, !voiceRecorder.isRequestingPermission else { return }
        if let preparedImage {
            Task {
                if await viewModel.sendImage(preparedImage) {
                    self.preparedImage = nil
                }
            }
        } else if viewModel.audioDraft != nil {
            viewModel.retryAudioDraft()
        } else {
            viewModel.sendMessage()
        }
    }

    @ViewBuilder
    private func bannerView(for banner: ChatViewModel.Banner) -> some View {
        switch banner {
        case .error(let message):
            errorBanner(message, actionTitle: "Закрыть", action: viewModel.dismissBanner)
        case .historyError:
            errorBanner("Не удалось загрузить чат", actionTitle: "Повторить", action: viewModel.retryHistory)
        case .olderHistoryError:
            errorBanner("Не удалось загрузить предыдущие сообщения", actionTitle: "Повторить") {
                if let first = viewModel.messages.first {
                    loadOlderMessages(preserving: first.localID)
                }
            }
        case .deliveryError:
            errorBanner("Не удалось отправить сообщение", actionTitle: "Повторить",
                        isActionDisabled: viewModel.isRetryingDelivery, action: viewModel.retryFailedMessages)
        case .offline:
            EmptyView()
        }
    }

    private func errorBanner(_ message: String, actionTitle: String, isActionDisabled: Bool = false, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(uiColor: .systemRed))
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer()
            Button(actionTitle, action: action)
                .disabled(isActionDisabled)
                .foregroundStyle(AppTheme.aqua)
        }
        .padding()
        .liquidGlassCard(
            cornerRadius: 18,
            tint: AppTheme.coral,
            secondaryTint: .white,
            innerDarkness: 0.42
        )
    }

    private func scrollToBottom(using proxy: ScrollViewProxy, animated: Bool) {
        guard !viewModel.messages.isEmpty else { return }

        Task { @MainActor in
            await Task.yield()

            if animated && !reduceMotion {
                withAnimation(.easeOut(duration: 0.24)) {
                    proxy.scrollTo(ChatScrollTarget.bottom, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(ChatScrollTarget.bottom, anchor: .bottom)
            }

            hasPerformedInitialScroll = true
        }
    }

    private func handleLastMessageChange(
        previousID: UUID?,
        newID: UUID?,
        using proxy: ScrollViewProxy
    ) {
        guard let newID, previousID != newID else { return }

        let shouldFollowMessage = previousID == nil || isNearBottom || viewModel.messages.last?.isOutgoing == true
        if shouldFollowMessage {
            hasNewMessagesBelow = false
            scrollToBottom(using: proxy, animated: previousID != nil)
        } else {
            hasNewMessagesBelow = true
        }
    }

    private func updateBottomProximity(bottomOffset: CGFloat, viewportHeight: CGFloat) {
        guard bottomOffset.isFinite, viewportHeight > 0 else { return }

        let nearBottomThreshold: CGFloat = 120
        let isNowNearBottom = bottomOffset <= viewportHeight + nearBottomThreshold
        isNearBottom = isNowNearBottom
        if isNowNearBottom {
            hasNewMessagesBelow = false
        }
    }

    private func loadOlderMessages(preserving anchorID: UUID) {
        guard hasPerformedInitialScroll, !viewModel.isLoadingOlderHistory else { return }
        olderHistoryAnchorID = anchorID
        viewModel.loadOlderMessages()
    }

    private func restoreScrollPosition(to anchorID: UUID, using proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo(anchorID, anchor: .top)
        }
    }

    private var toolbarBackgroundColor: Color { AppTheme.sidebar }
    private var toolbarDividerColor: Color { AppTheme.border }

    private var dayDividerIDs: Set<UUID> {
        var previous: Date?
        var starts: Set<UUID> = []
        for message in viewModel.messages {
            if let previous, Calendar.current.isDate(previous, inSameDayAs: message.createdAt) {
                // Existing day; only the first row gets a date marker.
            } else {
                starts.insert(message.localID)
            }
            previous = message.createdAt
        }
        return starts
    }

    private func dateDivider(for date: Date) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(AppTheme.border).frame(height: 0.5)
            Text(date.formatted(.dateTime.day().month(.abbreviated).year()))
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Rectangle().fill(AppTheme.border).frame(height: 0.5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

private struct NetworkStatusIndicator: View {
    let isOnline: Bool

    var body: some View {
        Image(systemName: isOnline ? "wifi" : "wifi.slash")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isOnline ? AppTheme.successInk : AppTheme.warningInk)
            .accessibilityLabel(isOnline ? "Сеть доступна" : "Нет сети")
    }
}

private struct ChatHeaderView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let chat: ChatListItem

    var body: some View {
        HStack(spacing: 9) {
            if !dynamicTypeSize.isAccessibilitySize {
                BackforthAvatar(initials: chat.initials, isGroup: chat.isGroup, size: 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.text)
                    .lineLimit(1)
                Text(chat.isGroup ? chat.participantsSummary ?? "\(chat.participantCount) участников" : "Личный чат")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MessageBubbleView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    let message: Message
    let isGroup: Bool

    var body: some View {
        VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 4) {
            if isGroup && !message.isOutgoing {
                Text(message.authorName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.infoInk)
                    .padding(.horizontal, 6)
            }

            VStack(alignment: .trailing, spacing: 8) {
                if message.repliedTo != nil {
                    Label("Ответ на сообщение", systemImage: "arrowshape.turn.up.left")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.messageMetadata)
                        .padding(8)
                        .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                }

                if let imageAttachment = message.attachments.first(where: { $0.kind == .image }) {
                    MessageAttachmentImageView(attachment: imageAttachment)
                }

                if let audioAttachment = message.attachments.first(where: { $0.kind == .audio }) {
                    VoiceMessageAttachmentView(
                        attachment: audioAttachment,
                        isOutgoing: message.isOutgoing
                    )
                }
                if !message.text.isEmpty || message.kind == .text {
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(AppTheme.text)
                        .multilineTextAlignment(.leading)
                        .italic(message.deletedAt != nil)
                        .fixedSize(horizontal: false, vertical: true)
                }

                metadata
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(message.isOutgoing ? AppTheme.outgoing : AppTheme.incoming,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isHighContrastDarkActive ? AppTheme.controlBorder : AppTheme.border,
                                  lineWidth: 0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isOutgoing ? .trailing : .leading)
        .padding(message.isOutgoing ? .leading : .trailing, dynamicTypeSize.isAccessibilitySize ? 12 : 48)
        .transition(reduceMotion ? .identity : .opacity)
    }

    private var metadata: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .trailing, spacing: 4) {
                    metadataContents
                }
            } else {
                HStack(spacing: 5) {
                    metadataContents
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(AppTheme.messageMetadata)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var metadataContents: some View {
        Text(message.createdAt, style: .time)
            .monospacedDigit()
        if message.editedAt != nil {
            Text("изменено")
        }
        if message.isOutgoing {
            MessageStatusView(status: message.status)
        }
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

private struct MessageAttachmentImageView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    let attachment: MessageAttachment

    var body: some View {
        Group {
            if let localPath = attachment.localPath,
               let localImage = UIImage(contentsOfFile: localPath.path) {
                Image(uiImage: localImage)
                    .resizable()
                    .scaledToFit()
            } else if let imageURL = attachment.url {
                AsyncImage(url: imageURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                    case .failure:
                        unavailable
                    case .empty:
                        placeholder
                    @unknown default:
                        unavailable
                    }
                }
            } else {
                unavailable
            }
        }
        .frame(maxWidth: 240, maxHeight: 240)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var unavailable: some View {
        Label("Фото недоступно", systemImage: "photo")
            .font(.footnote)
            .foregroundStyle(AppTheme.muted)
            .padding(16)
            .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(placeholderBackgroundColor)
            ProgressView()
        }
    }

    private var placeholderBackgroundColor: Color {
        if isHighContrastDarkActive {
            return Color(uiColor: .secondarySystemBackground)
        }
        return AppTheme.raised
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

private struct MessageSkeletonBubble: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    let isOutgoing: Bool

    var body: some View {
        HStack {
            if isOutgoing { Spacer(minLength: 54) }

            VStack(alignment: .leading, spacing: 8) {
                SkeletonView(isActive: true)
                    .frame(width: 140, height: 16)
                    .clipShape(Capsule())
                SkeletonView(isActive: true)
                    .frame(width: 190, height: 14)
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(backgroundColor)
            )

            if !isOutgoing { Spacer(minLength: 54) }
        }
    }

    private var backgroundColor: Color {
        if isHighContrastDarkActive {
            return Color(uiColor: .secondarySystemBackground)
        }
        return isOutgoing ? AppTheme.outgoing : AppTheme.incoming
    }

    private var isHighContrastDarkActive: Bool {
        colorScheme == .dark && container.highContrastDarkMode
    }
}

private struct ChatWallpaper: View {
    let isHighContrastDarkActive: Bool

    var body: some View {
        LiquidGlassBackground(
            accent: AppTheme.primary,
            secondaryAccent: AppTheme.aqua,
            tertiaryAccent: AppTheme.coral
        )
    }
}

private enum ChatScrollTarget: Hashable {
    case bottom
}

private struct GrowingMessageTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let minimumHeight: CGFloat
    let maximumLines: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        textView.textContainer.lineFragmentPadding = 5
        textView.isScrollEnabled = false
        textView.showsVerticalScrollIndicator = true
        textView.keyboardDismissMode = .interactive
        textView.textContainer.lineBreakMode = .byWordWrapping
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.accessibilityIdentifier = "messageComposerTextField"
        context.coordinator.textView = textView
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        if textView.text != text {
            textView.text = text
        }

        DispatchQueue.main.async { [weak coordinator = context.coordinator] in
            coordinator?.recalculateHeight()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingMessageTextView
        weak var textView: UITextView?

        init(parent: GrowingMessageTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView, textView.bounds.width > 0 else { return }

            let font = textView.font ?? .preferredFont(forTextStyle: .body)
            let insets = textView.textContainerInset.top + textView.textContainerInset.bottom
            let maximumHeight = ceil(font.lineHeight * CGFloat(parent.maximumLines) + insets)
            let fittingHeight = ceil(
                textView.sizeThatFits(
                    CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)
                ).height
            )
            let targetHeight = min(max(parent.minimumHeight, fittingHeight), maximumHeight)
            let shouldScroll = fittingHeight > maximumHeight

            if textView.isScrollEnabled != shouldScroll {
                textView.isScrollEnabled = shouldScroll
            }
            if abs(parent.measuredHeight - targetHeight) > 0.5 {
                parent.measuredHeight = targetHeight
            }
        }
    }
}

private enum ChatScrollSpace {
    static let name = "dialogueMessagesScroll"
}

private struct ChatBottomOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}


@MainActor
private final class VoiceMessageRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isRequestingPermission = false
    @Published private(set) var duration: TimeInterval = 0

    private let maximumDuration: TimeInterval = 120
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var completion: ((Data) -> Void)?
    private var errorHandler: ((String) -> Void)?
    private var permissionRequestID: UUID?

    var formattedDuration: String {
        Self.format(duration)
    }

    func start(
        onFinish: @escaping (Data) -> Void,
        onError: @escaping (String) -> Void
    ) {
        guard !isRecording, !isRequestingPermission else { return }
        completion = onFinish
        errorHandler = onError

        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            beginRecording()
        case .denied:
            fail("Разрешите доступ к микрофону в настройках iPhone")
        case .undetermined:
            let requestID = UUID()
            permissionRequestID = requestID
            isRequestingPermission = true
            session.requestRecordPermission { [weak self] granted in
                Task { @MainActor in
                    guard let self, self.permissionRequestID == requestID else { return }
                    self.permissionRequestID = nil
                    self.isRequestingPermission = false
                    if granted {
                        self.beginRecording()
                    } else {
                        self.fail("Без доступа к микрофону запись невозможна")
                    }
                }
            }
        @unknown default:
            fail("Не удалось определить разрешение на использование микрофона")
        }
    }

    func finish() {
        guard isRecording, let recorder else { return }
        isRecording = false
        timer?.invalidate()
        timer = nil
        let url = recorder.url
        let recordedDuration = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        duration = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        guard recordedDuration >= 0.5 else {
            try? FileManager.default.removeItem(at: url)
            fail("Голосовое сообщение слишком короткое")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url)
            let callback = completion
            resetCallbacks()
            callback?(data)
        } catch {
            try? FileManager.default.removeItem(at: url)
            fail("Не удалось прочитать записанное сообщение")
        }
    }

    func cancel() {
        permissionRequestID = nil
        isRequestingPermission = false
        guard recorder != nil || isRecording else {
            resetCallbacks()
            return
        }
        isRecording = false
        timer?.invalidate()
        timer = nil
        let url = recorder?.url
        recorder?.stop()
        recorder = nil
        duration = 0
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        resetCallbacks()
    }

    private func beginRecording() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-\(UUID().uuidString).m4a")
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true)

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                throw NSError(domain: "VoiceRecorder", code: 1)
            }
            self.recorder = recorder
            duration = 0
            isRecording = true
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let recorder = self.recorder else { return }
                    self.duration = min(recorder.currentTime, self.maximumDuration)
                    if recorder.currentTime >= self.maximumDuration {
                        self.finish()
                    }
                }
            }
        } catch {
            // cancel() clears callbacks; report the failure before clearing them.
            let callback = errorHandler
            cancel()
            try? FileManager.default.removeItem(at: url)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            callback?("Не удалось начать запись. Проверьте микрофон и повторите попытку")
        }
    }

    private func fail(_ message: String) {
        let callback = errorHandler
        resetCallbacks()
        callback?(message)
    }

    private func resetCallbacks() {
        completion = nil
        errorHandler = nil
    }

    private static func format(_ value: TimeInterval) -> String {
        let seconds = max(0, Int(value.rounded(.down)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct VoiceMessageAttachmentView: View {
    let attachment: MessageAttachment
    let isOutgoing: Bool
    @StateObject private var player = VoiceMessagePlayer()

    var body: some View {
        HStack(spacing: 12) {
            Button {
                guard let url = attachment.localPath ?? attachment.url else { return }
                player.toggle(url: url)
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.onAction)
                    .frame(width: 44, height: 44)
                    .background(
                        Circle()
                            .fill(AppTheme.primary)
                    )
            }
            .buttonStyle(.plain)
            .disabled(attachment.localPath == nil && attachment.url == nil)
            .accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести голосовое сообщение")

            VStack(alignment: .leading, spacing: 6) {
                ProgressView(
                    value: player.elapsed,
                    total: max(player.duration, 1)
                )
                .tint(AppTheme.primary)

                HStack {
                    Image(systemName: "waveform")
                    Text(player.timeLabel)
                        .font(.caption.monospacedDigit())
                }
                .foregroundStyle(AppTheme.messageMetadata)
            }
        }
        .frame(maxWidth: 260)
        .onDisappear { player.stop() }
    }
}

@MainActor
private final class VoiceMessagePlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0

    private var player: AVPlayer?
    private var loadedURL: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    var timeLabel: String {
        let displayed = duration > 0 ? duration : elapsed
        let seconds = max(0, Int(displayed.rounded(.down)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func toggle(url: URL) {
        if loadedURL != url {
            prepare(url: url)
        }
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0, elapsed >= duration - 0.2 {
                player.seek(to: .zero)
                elapsed = 0
            }
            player.play()
            isPlaying = true
        }
    }

    func stop() {
        player?.pause()
        isPlaying = false
        removeObservers()
        player = nil
        loadedURL = nil
    }

    private func prepare(url: URL) {
        stop()
        loadedURL = url
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak player] time in
            Task { @MainActor in
                guard let self else { return }
                let current = time.seconds
                if current.isFinite {
                    self.elapsed = max(0, current)
                }
                let total = player?.currentItem?.duration.seconds ?? 0
                if total.isFinite, total > 0 {
                    self.duration = total
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = false
                self.elapsed = self.duration
            }
        }
    }

    private func removeObservers() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
    }
}
