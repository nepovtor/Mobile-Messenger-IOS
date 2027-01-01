import Combine
import Foundation
import MatrixRustSDK
import SwiftUI

private enum MatrixVerificationEvent: Sendable {
    case request(SessionVerificationRequestDetails), accepted, started, data(SessionVerificationData), failed, cancelled, finished
}
private final class MatrixVerificationDelegate: SessionVerificationControllerDelegate, @unchecked Sendable {
    let update: @Sendable (MatrixVerificationEvent) -> Void
    init(_ update: @escaping @Sendable (MatrixVerificationEvent) -> Void) { self.update = update }
    func didReceiveVerificationRequest(details: SessionVerificationRequestDetails) { update(.request(details)) }
    func didAcceptVerificationRequest() { update(.accepted) }
    func didStartSasVerification() { update(.started) }
    func didReceiveVerificationData(data: SessionVerificationData) { update(.data(data)) }
    func didFail() { update(.failed) }
    func didCancel() { update(.cancelled) }
    func didFinish() { update(.finished) }
}

@MainActor
final class MatrixDeviceVerification: ObservableObject {
    enum Phase: Equatable { case idle, requested, waiting, comparing, done, cancelled, failed }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var peer = ""
    @Published private(set) var device = ""
    @Published private(set) var symbols: [(String, String)] = []
    @Published private(set) var decimals: [UInt16] = []
    @Published private(set) var incoming = false
    private(set) var flowToken = UUID()
    private var details: SessionVerificationRequestDetails?
    private let controller: SessionVerificationController
    private var delegate: MatrixVerificationDelegate?
    private var active = true
    private let ownUserID: String
    private let onRequest: () -> Void
    private var outgoing = false
    private var approvedToken: UUID?

    static func open(client: Client, ownUserID: String, onRequest: @escaping () -> Void) async throws -> MatrixDeviceVerification {
        let controller = try await client.getSessionVerificationController()
        return MatrixDeviceVerification(controller: controller, ownUserID: ownUserID, onRequest: onRequest)
    }
    init(controller: SessionVerificationController, ownUserID: String, onRequest: @escaping () -> Void) {
        self.controller = controller; self.ownUserID = ownUserID; self.onRequest = onRequest
        installDelegate()
    }
    private func installDelegate() {
        let token = flowToken
        let delegate = MatrixVerificationDelegate { [weak self] event in
            Task { @MainActor in
                guard let self, self.flowToken == token else { return }
                self.handle(event)
            }
        }
        self.delegate = delegate; controller.setDelegate(delegate: delegate)
    }
    var isPending: Bool { phase == .requested || phase == .waiting || phase == .comparing }
    private func handle(_ event: MatrixVerificationEvent) {
        guard active else { return }
        switch event {
        case .request(let details):
            guard !isPending else { return }
            self.details = details; incoming = true; outgoing = false
            peer = details.senderProfile.userId; device = details.deviceId
            symbols = []; decimals = []; flowToken = UUID(); approvedToken = nil; installDelegate(); phase = .requested; onRequest()
        case .accepted:
            guard isPending else { return }
            phase = .waiting
            if outgoing { Task { do { try await controller.startSasVerification() } catch { if active { phase = .failed } } } }
        case .started: if isPending { phase = .waiting }
        case .data(let data):
            guard isPending else { return }
            switch data {
            case .emojis(let emojis, _): symbols = emojis.map { ($0.symbol(), $0.description()) }; decimals = []
            case .decimals(let values): decimals = values; symbols = []
            }
            phase = .comparing
        case .finished:
            guard approvedToken == flowToken else { return }
            symbols = []; decimals = []; phase = .done
        case .failed: symbols = []; decimals = []; phase = .failed
        case .cancelled: symbols = []; decimals = []; phase = .cancelled
        }
    }
    func request(userID: String? = nil) async throws {
        guard active, !isPending else { throw MatrixWorkspaceError.sessionClosed }
        flowToken = UUID(); approvedToken = nil; installDelegate(); details = nil; incoming = false; outgoing = true
        peer = userID ?? ownUserID; device = ""; symbols = []; decimals = []; phase = .waiting
        do {
            if let userID { try await controller.requestUserVerification(userId: userID) }
            else { try await controller.requestDeviceVerification() }
        } catch { if active { phase = .failed }; throw error }
    }
    func accept(token: UUID) async throws {
        guard active, token == flowToken, incoming, phase == .requested, let details else { throw MatrixWorkspaceError.sessionClosed }
        try await controller.acknowledgeVerificationRequest(senderId: details.senderProfile.userId, flowId: details.flowId)
        try await controller.acceptVerificationRequest()
        if active { phase = .waiting }
    }
    func confirm(token: UUID) async throws {
        guard active, token == flowToken, phase == .comparing, !symbols.isEmpty || !decimals.isEmpty else { throw MatrixWorkspaceError.sessionClosed }
        approvedToken = token; symbols = []; decimals = []; phase = .waiting
        try await controller.approveVerification()
    }
    func mismatch(token: UUID) async throws {
        guard active, token == flowToken, phase == .comparing else { throw MatrixWorkspaceError.sessionClosed }
        approvedToken = nil
        try await controller.declineVerification()
        if active { symbols = []; decimals = []; phase = .cancelled }
    }
    func cancel() async {
        guard phase != .done else { return }
        approvedToken = nil
        if active, isPending { try? await controller.cancelVerification() }
        if active { symbols = []; decimals = []; phase = .cancelled }
    }
    func close() {
        active = false; approvedToken = nil; controller.setDelegate(delegate: nil); delegate = nil
        symbols = []; decimals = []; details = nil; flowToken = UUID()
    }
}

@MainActor
struct MatrixDeviceVerificationView: View {
    @ObservedObject var verification: MatrixDeviceVerification
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var busy = false

    private var comparable: Bool {
        verification.symbols.count == 7 || verification.decimals.count == 3
    }

    private func perform(_ operation: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { self.error = "Не удалось завершить проверку. Повторите её на обоих устройствах" }
        }
    }

    private var phaseTitle: String {
        switch verification.phase {
        case .idle: return "Проверка устройств"
        case .requested: return "Входящий запрос"
        case .waiting: return "Ожидаем второе устройство"
        case .comparing: return "Сравните проверочный код"
        case .done: return "Проверка завершена"
        case .cancelled: return "Проверка отменена"
        case .failed: return "Проверка не завершена"
        }
    }

    var body: some View {
        let token = verification.flowToken
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: verification.phase == .done ? "checkmark.shield" : "person.badge.shield.checkmark")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(verification.phase == .done ? AppTheme.successInk : AppTheme.infoInk)
                            .frame(width: 48, height: 48)
                            .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(phaseTitle).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            Text("Подтверждение связывает ключи с конкретным устройством или собеседником.")
                                .font(.subheadline).foregroundStyle(AppTheme.muted)
                        }
                    }
                    if !verification.peer.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Аккаунт проверки").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
                            Text(verification.peer).font(.footnote.monospaced()).textSelection(.enabled)
                            if !verification.device.isEmpty {
                                Text("Устройство: \(verification.device)").font(.caption).foregroundStyle(AppTheme.muted)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.border, lineWidth: 0.5) }
                    }
                    switch verification.phase {
                    case .idle:
                        Text("Отправьте запрос с одного из устройств").foregroundStyle(AppTheme.muted)
                    case .requested:
                        Text("Принимайте запрос только если ожидаете его от этого устройства или аккаунта.")
                            .foregroundStyle(AppTheme.muted)
                        Button("Принять запрос") { perform { try await verification.accept(token: token) } }
                            .buttonStyle(LiquidGlassProminentButtonStyle())
                            .disabled(busy)
                    case .waiting:
                        ProgressView("Откройте Backforth на другом устройстве. Дождитесь появления проверочного кода.")
                            .foregroundStyle(AppTheme.muted)
                    case .comparing:
                        Text("Сравните каждый символ или все числа лично либо по доверенному звонку. Не подтверждайте, если хотя бы один знак отличается.")
                            .font(.body)
                        if !verification.symbols.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                                ForEach(Array(verification.symbols.enumerated()), id: \.offset) { index, value in
                                    VStack(spacing: 5) {
                                        Text(String(index + 1)).font(.caption2.monospacedDigit()).foregroundStyle(AppTheme.muted)
                                        Text(value.0).font(.largeTitle)
                                        Text(value.1).font(.caption2).foregroundStyle(AppTheme.muted)
                                            .multilineTextAlignment(.center)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 90)
                                    .padding(6)
                                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.border, lineWidth: 0.5) }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("Символ \(index + 1): \(value.1)")
                                }
                            }
                        }
                        if !verification.decimals.isEmpty {
                            Text(verification.decimals.map(String.init).joined(separator: " · "))
                                .font(.title.monospacedDigit())
                                .frame(maxWidth: .infinity)
                                .padding(14)
                                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel("Числовой код проверки: \(verification.decimals.map(String.init).joined(separator: ", "))")
                        }
                        if !comparable {
                            Text("Проверочный код ещё не получен полностью. Дождитесь второго устройства.")
                                .font(.footnote).foregroundStyle(AppTheme.warningInk)
                        }
                        Button("Все коды совпадают") { perform { try await verification.confirm(token: token) } }
                            .buttonStyle(LiquidGlassProminentButtonStyle())
                            .disabled(busy || !comparable)
                        Button("Коды не совпадают", role: .destructive) { perform { try await verification.mismatch(token: token) } }
                            .buttonStyle(LiquidGlassSecondaryButtonStyle())
                            .disabled(busy)
                    case .done:
                        Label("SDK подтвердил завершение этой проверки. Другие устройства проверяются отдельно.", systemImage: "checkmark.circle")
                            .foregroundStyle(AppTheme.successInk)
                    case .cancelled:
                        Text("Никакого нового подтверждения не добавлено.").foregroundStyle(AppTheme.muted)
                    case .failed:
                        Text("Повторите проверку на обоих устройствах.").foregroundStyle(AppTheme.dangerInk)
                    }
                    if let error { Text(error).foregroundStyle(AppTheme.dangerInk).font(.footnote) }
                    if verification.isPending {
                        Button("Отменить проверку") { Task { await verification.cancel() } }
                            .buttonStyle(LiquidGlassSecondaryButtonStyle())
                            .disabled(busy)
                    }
                }
                .foregroundStyle(AppTheme.text)
                .padding(20)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Доверие")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Закрыть") { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }
}
