import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import AuthenticationServices
import Combine
import Foundation
import MatrixRustSDK
import SwiftUI
import UIKit

final class MatrixRoomListObserver: RoomListEntriesListener, @unchecked Sendable {
    func onUpdate(roomEntriesUpdate: [RoomListEntriesUpdate]) {}
}

final class MatrixAuthenticationObserver: ClientDelegate, @unchecked Sendable {
    private let revoked: @Sendable () -> Void
    init(revoked: @escaping @Sendable () -> Void) { self.revoked = revoked }
    func didReceiveAuthError(isSoftLogout: Bool) { revoked() }
    func onBackgroundTaskErrorReport(taskName: String, error: BackgroundTaskFailureReason) {}
}

private final class MatrixRecoveryProgressObserver: EnableRecoveryProgressListener, @unchecked Sendable {
    func onUpdate(status: EnableRecoveryProgress) {}
}

private final class MatrixTimelineObserver: TimelineListener, @unchecked Sendable {
    let update: @Sendable ([TimelineDiff]) -> Void
    init(_ update: @escaping @Sendable ([TimelineDiff]) -> Void) { self.update = update }
    func onUpdate(diff: [TimelineDiff]) { update(diff) }
}

struct NativeMatrixAttachment {
    let source: MediaSource
    let mimetype: String
    let size: UInt64
    let image: Bool

    init?(source: MediaSource, mimetype: String?, size: UInt64?, image: Bool) {
        let allowed: Set<String> = image ? ["image/jpeg", "image/png", "image/webp"]
            : ["audio/mp4", "audio/mpeg", "audio/ogg", "audio/webm", "audio/wav"]
        guard let mimetype, allowed.contains(mimetype), let size, size > 0, size <= 10 * 1024 * 1024,
              let data = source.toJson().data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let file = json["file"] as? [String: Any], file["v"] as? String == "v2",
              (file["hashes"] as? [String: String])?["sha256"] != nil else { return nil }
        self.source = source; self.mimetype = mimetype; self.size = size; self.image = image
    }
}

struct NativeMatrixMessage: Identifiable {
    let id: String
    let eventID: EventOrTransactionId
    let sender: String
    let body: String
    let own: Bool
    let date: Date
    let warning: String?
    let canRetry: Bool
    let editable: Bool
    let attachment: NativeMatrixAttachment?
}

@MainActor
final class NativeMatrixWorkspaceModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var config: NativeMatrixConfig?
    @Published var legacy = false
    @Published var busy = false
    @Published var ready = false
    @Published var revokedDevice = false
    @Published var error: String?
    @Published var messages: [NativeMatrixMessage] = []
    @Published var selected: UUID?
    @Published private(set) var openedChatID: UUID?
    @Published private(set) var recoveryNotice: String?
    @Published var text = ""
    @Published var recoveryKey = ""
    @Published var generatedRecoveryKey: String?
    @Published var deviceVerification: MatrixDeviceVerification?
    @Published var showDeviceVerification = false
    @Published var showRecoverySettings = false
    @Published var editing: EventOrTransactionId?
    private let metadata: MatrixMetadataService
    private let owner: UUID
    private let rememberConfiguration: (NativeMatrixConfig) -> Void
    private let factory = MatrixClientFactory()
    private var authObserver: MatrixAuthenticationObserver?
    private var authHandle: TaskHandle?
    private var client: Client?
    private var keychain: MatrixSessionKeychain?
    private var sync: SyncService?
    private var roomListObserver: MatrixRoomListObserver?
    private var roomListEntries: RoomListEntriesWithDynamicAdaptersResult?
    private var browser: ASWebAuthenticationSession?
    private var browserContinuation: CheckedContinuation<URL, Error>?
    private var authorization: OAuthAuthorizationData?
    private var timeline: Timeline?
    private var timelineObserver: MatrixTimelineObserver?
    private var timelineHandle: TaskHandle?
    private var timelineItems: [TimelineItem] = []
    private var generation = UUID()
    private var selectionGeneration = UUID()

    init(container: AppContainer, rememberConfiguration: @escaping (NativeMatrixConfig) -> Void = { _ in }) {
        self.rememberConfiguration = rememberConfiguration
        metadata = container.makeMatrixMetadataService()
        owner = container.sessionStore.currentUserID ?? SessionStore.Constants.defaultUserID
        super.init()
    }

    func loadConfiguration() async {
        error = nil
        let current = generation
        do {
            let result = try await metadata.config(owner: owner)
            guard generation == current else { return }
            if let result { rememberConfiguration(result) }
            config = result
            legacy = result == nil
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func connect() async {
        guard let config, !busy else { return }
        busy = true; error = nil
        let current = generation
        do {
            let registration = Bundle.main.object(forInfoDictionaryKey: "MATRIX_IOS_CLIENT_ID") as? String ?? ""
            guard !registration.isEmpty, !registration.contains("$("), registration.range(of: "^[0-7][0-9A-HJKMNP-TV-Z]{25}$", options: .regularExpression) != nil else {
                throw MatrixWorkspaceError.missingNativeRegistration
            }
            let vault = try MatrixSessionKeychain(config: config) { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    self.close()
                    self.error = "Не удалось сохранить обновлённую сессию. Переписка заблокирована"
                }
            }
            keychain = vault
            let next = try await factory.makeClient(homeserverURL: config.homeserverURL,
                userID: config.expectedUserID, deviceID: vault.deviceID, sessionDelegate: vault)
            guard generation == current else { vault.close(); return }
            client = next
            let authObserver = MatrixAuthenticationObserver { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    self.close(); self.revokedDevice = true
                    self.error = "Сессия устройства отозвана. Выполните вход на новом устройстве и восстановите ключи"
                }
            }
            self.authObserver = authObserver
            authHandle = try next.setDelegate(delegate: authObserver)
            if let restored = vault.restoredSession {
                try await next.restoreSession(session: restored)
            } else {
                var registrations: [String: String] = [:]
                for endpoint in [config.homeserverURL, config.issuerURL] {
                    let origin = endpoint.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    registrations[origin] = registration
                    registrations[origin + "/"] = registration
                }
                let oauth = OAuthConfiguration(clientName: "Backforth", redirectUri: "mobilemessenger://matrix/callback",
                    clientUri: config.homeserverURL.absoluteString, logoUri: nil, tosUri: nil, policyUri: nil,
                    staticRegistrations: registrations)
                let data = try await next.urlForOauth(oauthConfiguration: oauth, prompt: nil, loginHint: nil,
                                                     deviceId: vault.deviceID, additionalScopes: nil)
                guard generation == current, let url = URL(string: data.loginUrl()),
                      url.scheme == "https", url.host == config.issuerURL.host, url.port == config.issuerURL.port,
                      url.user == nil, url.password == nil else {
                    throw MatrixWorkspaceError.invalidConfiguration
                }
                authorization = data
                let callback = try await authenticate(url: url)
                guard generation == current else { throw MatrixWorkspaceError.sessionClosed }
                try await next.loginWithOauthCallback(callbackUrl: callback.absoluteString)
            }
            guard generation == current else { throw MatrixWorkspaceError.sessionClosed }
            let session = try next.session()
            guard session.userId == config.expectedUserID, session.deviceId == vault.deviceID else {
                try? await next.logout()
                throw MatrixWorkspaceError.invalidConfiguration
            }
            try vault.save(session)
            await next.encryption().waitForE2eeInitializationTasks()
            guard generation == current else { throw MatrixWorkspaceError.sessionClosed }
            await next.enableAllSendQueues(enable: false)
            let service = try await next.syncService().withOfflineMode().finish()
            guard generation == current else { await service.stop(); return }
            sync = service
            let roomListObserver = MatrixRoomListObserver()
            self.roomListObserver = roomListObserver
            let entries = try await service.roomListService().allRooms().entriesWithDynamicAdapters(pageSize: 100, listener: roomListObserver)
            guard generation == current else { entries.entriesStream().cancel(); return }
            _ = entries.controller().setFilter(kind: .all(filters: []))
            roomListEntries = entries
            deviceVerification = try await MatrixDeviceVerification.open(client: next, ownUserID: config.expectedUserID) { [weak self] in
                guard let self, self.generation == current else { return }
                if !self.showRecoverySettings { self.showDeviceVerification = true }
            }
            await service.start()
            guard generation == current else { return }
            ready = true
        } catch {
            if generation == current {
                let message = error.localizedDescription
                close()
                if let failure = error as? ClientError, case .MatrixApi(_, let code, _, _) = failure, code == "M_UNKNOWN_TOKEN" {
                    revokedDevice = true
                }
                self.error = message
            }
        }
        if generation == current { busy = false }
    }

    func replaceRevokedDevice() async {
        guard revokedDevice, !ready, !busy, let config else { return }
        do {
            // A confirmed SDK auth error is required. Keep the old encrypted
            // store and unsent queue; a new device never replays them silently.
            let old = try MatrixSessionKeychain(config: config, onFailure: {})
            try old.remove()
            revokedDevice = false
            await connect()
        } catch { self.error = "Не удалось закрыть учётные данные прежнего устройства" }
    }

    func open(chatID: UUID) async {
        guard ready, let client, let config else { return }
        let current = generation
        let selection = UUID(); selectionGeneration = selection
        selected = chatID; openedChatID = nil; messages = []; text = ""; editing = nil; error = nil
        timelineHandle?.cancel(); timelineHandle = nil
        timeline = nil; timelineItems = []
        do {
            let room = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
            guard generation == current, selectionGeneration == selection else { return }
            try await sync?.roomListService().setRoomSubscriptions(roomIds: [room.id()])
            let next = try await room.timeline()
            guard generation == current, selectionGeneration == selection else { return }
            timeline = next
            let observer = MatrixTimelineObserver { [weak self] diff in
                Task { @MainActor in
                    guard let self, self.generation == current, self.selectionGeneration == selection else { return }
                    self.apply(diff)
                }
            }
            timelineObserver = observer
            let handle = await next.addListener(listener: observer)
            guard generation == current, selectionGeneration == selection else { handle.cancel(); return }
            timelineHandle = handle
            openedChatID = chatID
            do { _ = try await next.paginateBackwards(numEvents: 50) }
            catch { if generation == current, selectionGeneration == selection { self.error = error.localizedDescription } }
        } catch {
            if generation == current, selectionGeneration == selection {
                openedChatID = nil; selectionGeneration = UUID()
                timelineHandle?.cancel(); timelineHandle = nil; timeline = nil; timelineItems = []; messages = []
                self.error = error.localizedDescription
            }
        }
    }

    private func protectedRoom(chatID: UUID, client: Client, config: NativeMatrixConfig, generation current: UUID) async throws -> Room {
        var descriptor = try await metadata.descriptor(chatID: chatID)
        try descriptor.validate(chatID: chatID, owner: config.expectedUserID)
        guard generation == current else { throw MatrixWorkspaceError.sessionClosed }
        if descriptor.roomID == nil {
            let roomID = try await client.createRoom(request: CreateRoomParameters(name: nil, isEncrypted: true,
                isDirect: descriptor.participants.count == 2, visibility: .private, preset: .privateChat,
                invite: descriptor.participants.map(\.matrixUserID).filter { $0 != config.expectedUserID }, historyVisibilityOverride: .joined))
            guard generation == current else { throw MatrixWorkspaceError.sessionClosed }
            do { descriptor = try await metadata.bind(chatID: chatID, roomID: roomID, epoch: descriptor.epoch) }
            catch {
                if let orphan = try? client.getRoom(roomId: roomID) { try? await orphan.leave() }
                throw error
            }
        }
        try descriptor.validate(chatID: chatID, owner: config.expectedUserID)
        guard generation == current, let roomID = descriptor.roomID else { throw MatrixWorkspaceError.sessionClosed }
        let room: Room
        if let existing = try client.getRoom(roomId: roomID), existing.membership() == .joined { room = existing }
        else { room = try await client.joinRoomById(roomId: roomID) }
        guard try await room.latestEncryptionState() == .encrypted, await room.isEncrypted() else {
            throw MatrixWorkspaceError.roomChanged
        }
        let expected = descriptor.participants.map(\.matrixUserID)
        try await validateMembership(room: room, expected: expected)
        for participant in expected {
            if let identity = try await client.encryption().userIdentity(userId: participant, fallbackToServer: true),
               identity.hasVerificationViolation() || (identity.wasPreviouslyVerified() && !identity.isVerified()) {
                throw MatrixWorkspaceError.roomChanged
            }
        }
        guard generation == current else { throw MatrixWorkspaceError.sessionClosed }
        // Membership and epoch may change during SDK device lookups. Require
        // a fresh backend snapshot and inspect current SDK membership again.
        let latest = try await metadata.descriptor(chatID: chatID)
        try latest.validateUnchanged(from: descriptor, owner: config.expectedUserID)
        guard generation == current, room.membership() == .joined,
              try await room.latestEncryptionState() == .encrypted, await room.isEncrypted() else {
            throw MatrixWorkspaceError.roomChanged
        }
        try await validateMembership(room: room, expected: expected)
        guard generation == current, room.membership() == .joined else { throw MatrixWorkspaceError.sessionClosed }
        return room
    }

    private func validateMembership(room: Room, expected: [String]) async throws {
        let iterator = try await room.members()
        guard iterator.len() <= 128 else { throw MatrixWorkspaceError.roomChanged }
        var actual: [String] = []
        while let chunk = iterator.nextChunk(chunkSize: 128), !chunk.isEmpty {
            actual += chunk.filter { $0.membership == .join || $0.membership == .invite }.map(\.userId)
        }
        guard actual.count == expected.count, Set(actual) == Set(expected) else { throw MatrixWorkspaceError.roomChanged }
    }

    func send() async {
        guard ready, !busy, let chatID = selected, let client, let config,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf16.count <= 4000 else { return }
        busy = true; let current = generation; let selection = selectionGeneration; let body = text; let editTarget = editing
        defer { if generation == current { busy = false } }
        do {
            guard client.encryption().verificationState() == .verified else {
                throw NSError(domain: "Matrix", code: 1, userInfo: [NSLocalizedDescriptionKey: "Восстановите ключи или подтвердите это устройство перед отправкой"])
            }
            let room = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
            guard generation == current, selectionGeneration == selection else { throw MatrixWorkspaceError.sessionClosed }
            let next = try await room.timeline()
            guard generation == current, selectionGeneration == selection,
                  client.encryption().verificationState() == .verified else {
                throw MatrixWorkspaceError.roomChanged
            }
            guard let content = next.createMessageContent(msgType: .text(content: TextMessageContent(body: body, formatted: nil))) else {
                throw MatrixWorkspaceError.roomChanged
            }
            room.enableSendQueue(enable: true)
            if let editTarget { try await next.edit(eventOrTransactionId: editTarget, newContent: .roomMessage(content: content)) }
            else { _ = try await next.send(msg: content) }
            if generation == current, selectionGeneration == selection { text = ""; editing = nil }
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func listChats() async throws -> [Chat] {
        guard ready else { throw MatrixWorkspaceError.sessionClosed }
        let current = generation
        let result = try await metadata.chats()
        guard ready, current == generation else { throw MatrixWorkspaceError.sessionClosed }
        return try result.map { try $0.asDomainChat() }
    }

    func sendAttachment(url: URL) async {
        guard ready, !busy, let chatID = selected, let client, let config, url.isFileURL else { return }
        busy = true; let current = generation; let selection = selectionGeneration
        defer { if generation == current { busy = false } }
        do {
            guard client.encryption().verificationState() == .verified else {
                throw NSError(domain: "MatrixAttachment", code: 1, userInfo: [NSLocalizedDescriptionKey: "Сначала подтвердите устройство"])
            }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isRegularFileKey])
            let mime = values.contentType?.preferredMIMEType ?? ""
            let image = ["image/jpeg", "image/png", "image/webp"].contains(mime)
            let audio = ["audio/mp4", "audio/mpeg", "audio/ogg", "audio/webm", "audio/wav"].contains(mime)
            guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 10 * 1024 * 1024, image || audio else {
                throw NSError(domain: "MatrixAttachment", code: 2, userInfo: [NSLocalizedDescriptionKey: "Выберите изображение или аудио размером до 10 МБ"])
            }
            let data = try Data(contentsOf: url)
            guard data.count == size else { throw MatrixWorkspaceError.roomChanged }
            let room = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
            guard generation == current, selectionGeneration == selection else { return }
            let next = try await room.timeline()
            guard generation == current, selectionGeneration == selection,
                  client.encryption().verificationState() == .verified else {
                throw MatrixWorkspaceError.roomChanged
            }
            let params = UploadParameters(source: .data(bytes: data, filename: String(url.lastPathComponent.prefix(160))),
                caption: nil, formattedCaption: nil, mentions: nil, inReplyTo: nil)
            room.enableSendQueue(enable: true)
            let handle: SendAttachmentJoinHandle
            if image {
                handle = try next.sendImage(params: params, thumbnailSource: nil,
                    imageInfo: ImageInfo(height: nil, width: nil, mimetype: mime, size: UInt64(size),
                        thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: nil))
            } else {
                handle = try next.sendAudio(params: params, audioInfo: AudioInfo(duration: nil, size: UInt64(size), mimetype: mime))
            }
            // SDK encryption, upload, durable queue and hash metadata remain one operation.
            try await handle.join()
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func downloadAttachment(_ message: NativeMatrixMessage) async throws -> Data {
        guard ready, let chatID = selected, let client, let config, let attachment = message.attachment else {
            throw MatrixWorkspaceError.sessionClosed
        }
        let current = generation; let selection = selectionGeneration
        _ = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
        guard generation == current, selectionGeneration == selection,
              messages.contains(where: { $0.id == message.id && $0.attachment?.source.toJson() == attachment.source.toJson() }) else {
            throw MatrixWorkspaceError.sessionClosed
        }
        // The SDK verifies the encrypted media hash and decrypts with its descriptor.
        let data = try await client.getMediaContent(mediaSource: attachment.source)
        guard generation == current, selectionGeneration == selection, data.count == Int(attachment.size),
              messages.contains(where: { $0.id == message.id && $0.attachment != nil }) else {
            throw MatrixWorkspaceError.sessionClosed
        }
        return data
    }

    func redact(_ message: NativeMatrixMessage) async {
        guard message.own, let chatID = selected, let client, let config, !busy else { return }
        let current = generation; let selection = selectionGeneration
        busy = true
        defer { if generation == current { busy = false } }
        do {
            let room = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
            guard generation == current, selectionGeneration == selection else { return }
            let next = try await room.timeline()
            guard generation == current, selectionGeneration == selection else { return }
            try await next.redactEvent(eventOrTransactionId: message.eventID, reason: nil)
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func retry(_ message: NativeMatrixMessage) async {
        guard message.own, message.canRetry, let chatID = selected, let client, let config, !busy else { return }
        let current = generation; let selection = selectionGeneration
        busy = true
        defer { if generation == current { busy = false } }
        do {
            guard client.encryption().verificationState() == .verified else { throw MatrixWorkspaceError.roomChanged }
            let room = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
            guard generation == current, selectionGeneration == selection else { return }
            let next = try await room.timeline()
            guard generation == current, selectionGeneration == selection,
                  client.encryption().verificationState() == .verified else { return }
            room.enableSendQueue(enable: true)
            _ = try await next.retrySend(itemId: message.eventID, target: .event)
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func requestDeviceVerification(peer: Bool = false) async {
        guard let deviceVerification, !busy else { return }
        if deviceVerification.isPending { showDeviceVerification = true; return }
        let current = generation; let selection = selectionGeneration
        do {
            var userID: String?
            if peer {
                guard let chatID = selected, let client, let config else { throw MatrixWorkspaceError.roomChanged }
                _ = try await protectedRoom(chatID: chatID, client: client, config: config, generation: current)
                let descriptor = try await metadata.descriptor(chatID: chatID)
                try descriptor.validate(chatID: chatID, owner: config.expectedUserID)
                let peers = descriptor.participants.filter { $0.matrixUserID != config.expectedUserID }
                guard peers.count == 1 else { throw MatrixWorkspaceError.roomChanged }
                userID = peers[0].matrixUserID
            }
            guard generation == current, !peer || selectionGeneration == selection else { return }
            showDeviceVerification = true
            try await deviceVerification.request(userID: userID)
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func setupRecovery() async {
        guard let client, let config, !busy else { return }
        let current = generation; busy = true; error = nil; recoveryNotice = nil
        defer { if generation == current { busy = false } }
        do {
            let encryption = client.encryption()
            await encryption.waitForE2eeInitializationTasks()
            guard generation == current else { return }
            guard encryption.recoveryState() == .disabled,
                  let identity = try await encryption.userIdentity(userId: config.expectedUserID, fallbackToServer: true), identity.isVerified() else {
                throw NSError(domain: "Matrix", code: 3, userInfo: [NSLocalizedDescriptionKey: "У аккаунта уже есть ключи или устройство не подтверждено. Восстановите существующий ключ либо проверьте устройство"])
            }
            let key = try await encryption.enableRecovery(waitForBackupsToUpload: true, passphrase: nil, progressListener: MatrixRecoveryProgressObserver())
            if generation == current { generatedRecoveryKey = key }
        } catch { if generation == current { self.error = error.localizedDescription } }
    }

    func recover() async {
        guard let client, !busy else { return }
        let current = generation; let key = recoveryKey
        recoveryKey = ""; busy = true; error = nil; recoveryNotice = nil
        do {
            try await client.encryption().recover(recoveryKey: key)
            if generation == current { recoveryNotice = "Ключи восстановлены. Доступная история появится после синхронизации." }
        }
        catch { if generation == current { self.error = error.localizedDescription } }
        if generation == current { busy = false }
    }

    func loadEarlier() async {
        let current = generation; let selection = selectionGeneration
        do { _ = try await timeline?.paginateBackwards(numEvents: 50) }
        catch { if generation == current, selectionGeneration == selection { self.error = error.localizedDescription } }
    }

    func close() {
        generation = UUID(); selectionGeneration = UUID()
        browser?.cancel(); browser = nil
        browserContinuation?.resume(throwing: MatrixWorkspaceError.sessionClosed); browserContinuation = nil
        authorization = nil
        authHandle?.cancel(); authHandle = nil; authObserver = nil
        keychain?.close(); keychain = nil
        deviceVerification?.close(); deviceVerification = nil; showDeviceVerification = false; showRecoverySettings = false
        timelineHandle?.cancel(); timelineHandle = nil; timelineObserver = nil
        roomListEntries?.entriesStream().cancel(); roomListEntries = nil; roomListObserver = nil
        let previous = sync; sync = nil
        let previousClient = client
        Task { await previousClient?.enableAllSendQueues(enable: false); await previous?.stop() }
        timeline = nil; timelineItems = []; messages = []; openedChatID = nil
        client = nil; ready = false; busy = false; recoveryKey = ""; generatedRecoveryKey = nil; recoveryNotice = nil; text = ""; editing = nil
    }

    private func authenticate(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            browserContinuation = continuation
            let current = generation
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "mobilemessenger") { [weak self] callback, error in
                Task { @MainActor in
                    guard let self, self.generation == current, let pending = self.browserContinuation else { return }
                    self.browserContinuation = nil; self.browser = nil
                    if let error { pending.resume(throwing: error) }
                    else if let callback, callback.host == "matrix", callback.path == "/callback" { pending.resume(returning: callback) }
                    else { pending.resume(throwing: MatrixWorkspaceError.invalidConfiguration) }
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = true
            browser = session
            if !session.start() {
                browserContinuation = nil; browser = nil
                continuation.resume(throwing: MatrixWorkspaceError.invalidConfiguration)
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    private func apply(_ diffs: [TimelineDiff]) {
        for diff in diffs {
            switch diff {
            case .append(let values): timelineItems.append(contentsOf: values)
            case .clear: timelineItems.removeAll()
            case .pushFront(let value): timelineItems.insert(value, at: 0)
            case .pushBack(let value): timelineItems.append(value)
            case .popFront: if !timelineItems.isEmpty { timelineItems.removeFirst() }
            case .popBack: _ = timelineItems.popLast()
            case .insert(let index, let value): if Int(index) <= timelineItems.count { timelineItems.insert(value, at: Int(index)) }
            case .set(let index, let value): if Int(index) < timelineItems.count { timelineItems[Int(index)] = value }
            case .remove(let index): if Int(index) < timelineItems.count { timelineItems.remove(at: Int(index)) }
            case .truncate(let length): timelineItems = Array(timelineItems.prefix(Int(length)))
            case .reset(let values): timelineItems = values
            }
        }
        messages = timelineItems.compactMap { item in
            guard let event = item.asEvent(), case .msgLike(let content) = event.content else { return nil }
            let info = event.lazyProvider.debugInfo()
            func encrypted(_ json: String?) -> Bool {
                guard let json, let data = json.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
                return object["type"] as? String == "m.room.encrypted"
            }
            if event.isRemote && (!encrypted(info.originalJson) || (info.latestEditJson != nil && !encrypted(info.latestEditJson))) { return nil }
            let body: String
            var attachment: NativeMatrixAttachment?
            switch content.kind {
            case .message(let message):
                body = message.body
                switch message.msgType {
                case .image(let media): attachment = NativeMatrixAttachment(source: media.source, mimetype: media.info?.mimetype, size: media.info?.size, image: true)
                case .audio(let media): attachment = NativeMatrixAttachment(source: media.source, mimetype: media.info?.mimetype, size: media.info?.size, image: false)
                default: break
                }
            case .redacted: body = "Сообщение удалено"
            case .unableToDecrypt: body = "Не удалось расшифровать сообщение"
            default: return nil
            }
            let id: String
            switch event.eventOrTransactionId {
            case .eventId(let value): id = value
            case .transactionId(let value): id = value
            }
            let warning: String?
            let canRetry: Bool
            if !event.isRemote {
                switch event.localSendState {
                case .sendingFailed?: warning = "Не отправлено"; canRetry = true
                case .sent?: warning = "Отправлено"; canRetry = false
                default: warning = "Ожидает отправки"; canRetry = false
                }
            }
            else {
                canRetry = false
                switch event.lazyProvider.getShields(strict: true) {
                case .none: warning = nil
                default: warning = "Устройство отправителя не подтверждено"
                }
            }
            return NativeMatrixMessage(id: id, eventID: event.eventOrTransactionId, sender: event.sender,
                body: body, own: event.isOwn, date: Date(timeIntervalSince1970: Double(event.timestamp) / 1000), warning: warning, canRetry: canRetry, editable: event.isEditable && attachment == nil, attachment: attachment)
        }
    }
}

@MainActor
struct MatrixChatEntryView: View {
    @ObservedObject var container: AppContainer
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let initialChat: ChatListItem?
    @StateObject private var model: NativeMatrixWorkspaceModel
    @State private var choosingAttachment = false
    @State private var deletionTarget: NativeMatrixMessage?
    @State private var confirmingDeletion = false
    @State private var showingTrustDetails = false
    init(container: AppContainer, initialChat: ChatListItem? = nil) {
        self.container = container
        self.initialChat = initialChat
        _model = StateObject(wrappedValue: container.makeNativeMatrixWorkspace())
    }
    var body: some View {
        Group {
            if model.legacy {
                if let initialChat { LegacyDialogueView(chat: initialChat, container: container) }
                else { ChatListView(container: container) }
            } else if model.ready {
                if let initialChat { conversation(id: initialChat.id, title: initialChat.title) }
                else { ChatListView(container: container, matrix: model) }
            } else {
                unlockView
            }
        }
        .sheet(isPresented: $model.showDeviceVerification, onDismiss: { Task { await model.deviceVerification?.cancel() } }) {
            if let verification = model.deviceVerification { MatrixDeviceVerificationView(verification: verification) }
        }
        .sheet(isPresented: $model.showRecoverySettings, onDismiss: {
            if model.deviceVerification?.isPending == true { model.showDeviceVerification = true }
        }) {
            NativeMatrixRecoveryView(model: model)
        }
        .task { if model.config == nil && !model.legacy { await model.loadConfiguration() } }
    }

    private var unlockView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "lock")
                        .font(.title2.weight(.semibold))
                        .frame(width: 52, height: 52)
                        .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHidden(true)
                    Text("BACKFORTH").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(AppTheme.muted)
                    Text("Открыть переписку").font(.largeTitle.weight(.bold))
                    Text("Локальные ключи устройства хранятся в Связке ключей. Для нового входа подтвердите номер телефона.")
                        .font(.body).foregroundStyle(AppTheme.muted)
                }
                if model.config != nil {
                    if model.revokedDevice {
                        NativeMatrixNotice(symbol: "exclamationmark.shield", title: "Прежнее устройство отозвано", detail: "Неотправленные сообщения останутся в старом хранилище и не будут отправлены повторно.", tint: AppTheme.warningInk)
                        Button {
                            Task { await model.replaceRevokedDevice() }
                        } label: { Text("Войти на новом устройстве") }
                        .buttonStyle(LiquidGlassProminentButtonStyle())
                        .disabled(model.busy)
                    } else {
                        Button {
                            Task { await model.connect() }
                        } label: {
                            if model.busy { ProgressView().tint(AppTheme.onAction) }
                            else { Label("Открыть переписку", systemImage: "lock.open") }
                        }
                        .buttonStyle(LiquidGlassProminentButtonStyle())
                        .disabled(model.busy)
                    }
                } else if model.error == nil {
                    ProgressView("Проверяем настройки переписки")
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Button("Повторить проверку настроек") { Task { await model.loadConfiguration() } }
                        .buttonStyle(LiquidGlassSecondaryButtonStyle())
                }
                if let error = model.error {
                    NativeMatrixNotice(symbol: "exclamationmark.circle", title: "Не удалось открыть переписку", detail: error, tint: AppTheme.dangerInk)
                }
                NativeMatrixNotice(symbol: "key", title: "Перенос истории", detail: "Если восстановление было настроено, для доступа к истории на другом устройстве нужен отдельный ключ восстановления.", tint: AppTheme.infoInk)
            }
            .foregroundStyle(AppTheme.text)
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Безопасность")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func conversation(id: UUID, title: String) -> some View {
        let opened = model.openedChatID == id
        return VStack(spacing: 0) {
            Button { showingTrustDetails = true } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: opened ? "lock.fill" : "lock")
                        .foregroundStyle(AppTheme.infoInk)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(opened ? "Защищённая история открыта" : model.error == nil ? "Проверяем комнату и ключи" : "История пока недоступна")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.text)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text("Отправка проверяет ключи и состав участников. Подтверждение устройств доступно в меню.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "info.circle")
                        .foregroundStyle(AppTheme.infoInk)
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .background(AppTheme.surface)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Подробнее о проверке ключей и участников")
            .overlay(alignment: .bottom) { Divider().overlay(AppTheme.border) }

            if let error = model.error {
                NativeMatrixNotice(symbol: "exclamationmark.circle", title: "Переписка требует внимания", detail: error, tint: AppTheme.dangerInk)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if opened {
                        Button("Загрузить более ранние сообщения") { Task { await model.loadEarlier() } }
                            .font(.footnote)
                            .foregroundStyle(AppTheme.muted)
                            .frame(maxWidth: .infinity, minHeight: 44)
                        if model.messages.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "text.bubble").font(.largeTitle).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
                                Text("История пуста").font(.headline)
                                Text("Напишите первое сообщение.").font(.subheadline).foregroundStyle(AppTheme.muted)
                            }.frame(maxWidth: .infinity).padding(.vertical, 36)
                        }
                        ForEach(model.messages) { message in
                            messageBubble(message)
                        }
                    } else if model.error == nil {
                        ProgressView("Открываем историю")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        Button("Проверить комнату снова") { Task { await model.open(chatID: id) } }
                            .buttonStyle(LiquidGlassSecondaryButtonStyle())
                    }
                }.padding(16)
            }
            .defaultScrollAnchor(.bottom)
            if opened {
                Divider().overlay(AppTheme.border)
                if model.editing != nil {
                    HStack {
                        Text("Редактирование сообщения")
                            .font(.footnote.weight(.medium))
                        Spacer(minLength: 8)
                        Button("Отменить") { model.editing = nil; model.text = "" }
                            .frame(minHeight: 44)
                    }.padding(.horizontal, 16)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    if model.editing == nil {
                        Button { choosingAttachment = true } label: {
                            Image(systemName: "paperclip")
                                .font(.title3.weight(.medium))
                                .frame(width: 44, height: 44)
                                .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .accessibilityLabel("Прикрепить изображение или аудио")
                        .disabled(model.busy)
                    }
                    TextField("Сообщение", text: $model.text, axis: .vertical)
                        .lineLimit(1...5)
                        .padding(12)
                        .frame(minHeight: 44)
                        .background(AppTheme.control, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.controlBorder, lineWidth: 1) }
                    Button { Task { await model.send() } } label: {
                        Image(systemName: model.editing == nil ? "arrow.up" : "checkmark")
                            .font(.headline)
                            .foregroundStyle(AppTheme.onAction)
                            .frame(width: 44, height: 44)
                            .background(AppTheme.primary, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityLabel(model.editing == nil ? "Отправить сообщение" : "Сохранить сообщение")
                    .disabled(model.busy || model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(model.busy || model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
                }.padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
        .foregroundStyle(AppTheme.text)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Подтвердить устройство", systemImage: "iphone.and.arrow.forward") { Task { await model.requestDeviceVerification() } }
                    Button("Проверить собеседника", systemImage: "person.badge.shield.checkmark") { Task { await model.requestDeviceVerification(peer: true) } }.disabled(!opened)
                    Button("Ключи и восстановление", systemImage: "key") { model.showRecoverySettings = true }
                    Button("Как проверяется переписка", systemImage: "info.circle") { showingTrustDetails = true }
                } label: { Label("Безопасность переписки", systemImage: "lock.shield") }
            }
        }
        .sheet(isPresented: $showingTrustDetails, onDismiss: {
            if model.deviceVerification?.isPending == true { model.showDeviceVerification = true }
        }) {
            NativeMatrixTrustDetailsView(opened: opened)
        }
        .confirmationDialog("Удалить сообщение?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
            Button("Удалить сообщение", role: .destructive) {
                if let message = deletionTarget { Task { await model.redact(message) } }
                deletionTarget = nil
            }
            Button("Отменить", role: .cancel) { deletionTarget = nil }
        } message: { Text("Сообщение будет удалено из защищённой переписки.") }
        .fileImporter(isPresented: $choosingAttachment, allowedContentTypes: [.jpeg, .png, .webP, .audio]) { result in
            switch result {
            case .success(let url): Task { await model.sendAttachment(url: url) }
            case .failure: model.error = "Не удалось открыть файл"
            }
        }
        .task(id: id) { await model.open(chatID: id) }
    }

    private func messageBubble(_ message: NativeMatrixMessage) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.own { Spacer(minLength: 28) }
            VStack(alignment: .leading, spacing: 7) {
                if !message.own {
                    Text(message.sender).font(.caption).foregroundStyle(AppTheme.messageMetadata)
                        .lineLimit(2)
                }
                Text(message.body).font(.body).textSelection(.enabled)
                if message.attachment != nil { NativeMatrixAttachmentView(model: model, message: message) }
                HStack(spacing: 6) {
                    if let warning = message.warning {
                        Label(warning, systemImage: message.canRetry ? "exclamationmark.circle" : warning == "Отправлено" ? "checkmark" : warning == "Ожидает отправки" ? "clock" : "shield.lefthalf.filled")
                            .font(.caption2)
                            .foregroundStyle(message.canRetry ? AppTheme.dangerInk : warning == "Отправлено" ? AppTheme.successInk : warning == "Ожидает отправки" ? AppTheme.messageMetadata : AppTheme.warningInk)
                    }
                    Text(message.date, style: .time).font(.caption2.monospacedDigit()).foregroundStyle(AppTheme.messageMetadata)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(12)
            .background(message.own ? AppTheme.outgoing : AppTheme.incoming, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(AppTheme.border, lineWidth: 0.5) }
            .contextMenu {
                if message.own {
                    if message.editable { Button("Изменить", systemImage: "pencil") { model.editing = message.eventID; model.text = message.body } }
                    if message.canRetry { Button("Повторить отправку", systemImage: "arrow.clockwise") { Task { await model.retry(message) } } }
                    Button("Удалить", role: .destructive) { deletionTarget = message; confirmingDeletion = true }
                }
            }
            if !message.own { Spacer(minLength: 28) }
        }
    }
}

private struct NativeMatrixNotice: View {
    let symbol: String
    let title: String
    let detail: String
    let tint: Color
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.medium))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                Text(detail).font(.footnote).foregroundStyle(AppTheme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.border, lineWidth: 0.5) }
        .accessibilityElement(children: .combine)
    }
}

private struct NativeMatrixTrustDetailsView: View {
    let opened: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NativeMatrixNotice(symbol: "lock", title: opened ? "Защищённая история открыта" : "История пока недоступна", detail: "Отображаются защищённые сообщения. Некоторые сообщения могут остаться недоступными, если на этом устройстве нет нужных ключей.", tint: AppTheme.infoInk)
                    NativeMatrixNotice(symbol: "person.badge.shield.checkmark", title: "Проверка перед отправкой", detail: "Перед отправкой проверяются ключи и состав участников. Если проверка не проходит, сообщение не отправляется в обычном режиме.", tint: AppTheme.infoInk)
                    NativeMatrixNotice(symbol: "checkmark.shield", title: "Подтверждение устройств", detail: "Открытая история не означает, что все устройства собеседника подтверждены. Для ручной проверки откройте меню «Безопасность переписки». Подтверждайте только полностью совпадающий код.", tint: AppTheme.infoInk)
                }
                .padding(20)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Безопасность")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

@MainActor
private struct NativeMatrixRecoveryView: View {
    @ObservedObject var model: NativeMatrixWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    NativeMatrixNotice(symbol: "key", title: "Ключи и восстановление", detail: "Используйте существующий ключ, если восстановление уже настроено. Новый ключ не заменяет ключи другого устройства.", tint: AppTheme.infoInk)
                    Button("Настроить восстановление впервые") { Task { await model.setupRecovery() } }
                        .buttonStyle(LiquidGlassSecondaryButtonStyle())
                        .disabled(model.busy || model.generatedRecoveryKey != nil)
                    if let key = model.generatedRecoveryKey {
                        VStack(alignment: .leading, spacing: 12) {
                            NativeMatrixNotice(symbol: "exclamationmark.shield", title: "Сохраните секретный ключ", detail: "Храните его в менеджере паролей или офлайн. Не отправляйте в чат и не показывайте другим людям.", tint: AppTheme.warningInk)
                            Text(key)
                                .font(.body.monospaced())
                                .textSelection(.enabled)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel("Секретный ключ восстановления: \(key)")
                            Button("Я сохранил ключ — скрыть") { model.generatedRecoveryKey = nil }
                                .buttonStyle(LiquidGlassProminentButtonStyle())
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Есть ключ восстановления?").font(.headline)
                        SecureField("Введите существующий ключ", text: $model.recoveryKey)
                            .textContentType(nil).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(14)
                            .background(AppTheme.control, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.controlBorder, lineWidth: 1) }
                            .disabled(model.busy || model.generatedRecoveryKey != nil)
                        Button("Восстановить ключи") { Task { await model.recover() } }
                            .buttonStyle(LiquidGlassProminentButtonStyle())
                            .disabled(model.busy || model.recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.generatedRecoveryKey != nil)
                    }
                    if model.busy { ProgressView("Работаем с ключами") }
                    if let notice = model.recoveryNotice {
                        NativeMatrixNotice(symbol: "checkmark.circle", title: "Восстановление завершено", detail: notice, tint: AppTheme.successInk)
                    }
                    if let error = model.error {
                        NativeMatrixNotice(symbol: "exclamationmark.circle", title: "Проверьте настройки ключей", detail: error, tint: AppTheme.dangerInk)
                    }
                }
                .padding(20)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(AppTheme.text)
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Восстановление")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }.disabled(model.generatedRecoveryKey != nil || model.busy)
                }
            }
        }
        .interactiveDismissDisabled(model.generatedRecoveryKey != nil || model.busy)
    }
}

@MainActor
private struct NativeMatrixAttachmentView: View {
    @ObservedObject var model: NativeMatrixWorkspaceModel
    let message: NativeMatrixMessage
    @State private var image: UIImage?
    @State private var player: AVAudioPlayer?
    @State private var download: Task<Void, Never>?
    @State private var error: String?
    @State private var active = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 320) }
            else if let player {
                Button("Воспроизвести аудио") { player.currentTime = 0; player.play() }
                Button("Остановить") { player.stop() }
            } else {
                Button(download == nil ? "Открыть вложение" : "Проверяем вложение…") { open() }.disabled(download != nil)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .onAppear { active = true }
        .onDisappear { active = false; download?.cancel(); download = nil; player?.stop(); player = nil; image = nil }
    }

    private func open() {
        guard download == nil else { return }
        error = nil
        download = Task { @MainActor in
            defer { if active { download = nil } }
            do {
                let data = try await model.downloadAttachment(message)
                guard active, !Task.isCancelled else { return }
                if message.attachment?.image == true {
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 2048,
                            kCGImageSourceCreateThumbnailWithTransform: true
                          ] as CFDictionary) else { throw MatrixWorkspaceError.roomChanged }
                    image = UIImage(cgImage: thumbnail)
                } else { player = try AVAudioPlayer(data: data); player?.prepareToPlay() }
            } catch { if active && !Task.isCancelled { self.error = "Не удалось проверить и открыть вложение" } }
        }
    }
}
