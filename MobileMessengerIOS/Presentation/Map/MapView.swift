import SwiftUI
import MapKit

struct MapView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var viewModel: MapViewModel
    @StateObject private var permissionManager = LocationPermissionManager()
    @State private var mapPosition: MapCameraPosition
    @State private var openedChat: ChatListItem?

    private static let defaultRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 53.9, longitude: 27.56),
        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
    )

    @MainActor
    init(container: AppContainer) {
        _viewModel = StateObject(wrappedValue: container.makeMapViewModel())
        _mapPosition = State(initialValue: .region(Self.defaultRegion))
    }

    var body: some View {
        NavigationStack {
            mapContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let marker = viewModel.selectedMarker {
                        MapLocationDetailCard(
                            marker: marker,
                            isOpeningChat: viewModel.openingChatPhone == marker.phone,
                            onDismiss: { viewModel.selectedMarker = nil }
                        ) {
                            Task {
                                if let chat = await viewModel.openChat(for: marker) {
                                    openedChat = chat
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(AppTheme.background)
                    }
                }
            .navigationTitle("Карта")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $openedChat) { chat in
                DialogueView(chat: chat)
            }
            .overlay(alignment: .top) {
                VStack(spacing: 10) {
                    if let infoMessage = viewModel.infoMessage {
                        BannerMessageView(
                            message: infoMessage,
                            systemImage: "location.circle.fill",
                            tint: AppTheme.mint
                        )
                    } else if let errorMessage = viewModel.errorMessage {
                        BannerMessageView(
                            message: errorMessage,
                            systemImage: "location.slash.fill",
                            tint: AppTheme.coral
                        )
                    }
                }
                .padding()
            }
            .task {
                viewModel.handleSessionChange(sessionStore.state)
                viewModel.onAppear(
                    using: permissionManager,
                    isApplicationActive: scenePhase == .active
                )
            }
            .onChange(of: sessionStore.state) { _, newState in
                permissionManager.stopTracking()
                viewModel.handleSessionChange(newState)
                viewModel.onAppear(
                    using: permissionManager,
                    isApplicationActive: scenePhase == .active
                )
            }
            .onChange(of: scenePhase) { _, newPhase in
                viewModel.setApplicationActive(newPhase == .active, using: permissionManager)
            }
        }
    }

    @ViewBuilder
    private var mapContent: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView { mapLayout }
        } else {
            mapLayout
        }
    }

    private var mapLayout: some View {
        VStack(spacing: 14) {
            MapPrivacyCard()
                .padding(.horizontal, 16)
                .padding(.top, 10)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) { locationActions }
                    .padding(.horizontal, 16)
            } else {
                HStack(spacing: 10) { locationActions }
                    .padding(.horizontal, 16)
            }

            if let authorizationMessage = permissionManager.authorizationMessage() {
                Text(authorizationMessage)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                Image(systemName: trackingStatusSymbol)
                    .foregroundStyle(trackingStatusTint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.trackingStatus.title)
                        .font(.footnote.weight(.semibold))
                    if let updatedAt = viewModel.lastLocationUpdateAt {
                        Text(updatedAt, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.muted)
                    }
                }
                Spacer()
            }
            .padding(12)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)

            ZStack {
                Map(position: $mapPosition) {
                    ForEach(viewModel.markers) { marker in
                        Annotation(marker.title, coordinate: marker.coordinate) {
                            if marker.isCurrentUser {
                                MapMarkerBadge(
                                    title: marker.title,
                                    isCurrentUser: true,
                                    isOutdated: marker.isOutdated
                                )
                            } else {
                                Button {
                                    viewModel.selectedMarker = marker
                                } label: {
                                    MapMarkerBadge(
                                        title: marker.title,
                                        isCurrentUser: false,
                                        isOutdated: marker.isOutdated
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AppTheme.controlBorder, lineWidth: 1)
                }
                .onAppear {
                    syncMapPosition()
                }
                .onChange(of: MapRegionKey(viewModel.region)) {
                    syncMapPosition()
                }

                if viewModel.contactLocations.isEmpty && !viewModel.isLoading {
                    VStack(spacing: 8) {
                        Image(systemName: "mappin.slash")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(AppTheme.muted)
                            .accessibilityHidden(true)
                        Text("Геолокация не передаётся")
                            .font(.headline)
                        Text(viewModel.emptyStateMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .frame(maxWidth: 280)
                    .liquidGlassCard(cornerRadius: 14)
                    .padding(16)
                    .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 320 : 120, maxHeight: .infinity)
        }
        .background(
            LiquidGlassBackground(
                accent: AppTheme.primary,
                secondaryAccent: AppTheme.aqua,
                tertiaryAccent: AppTheme.mint
            )
        )
    }

    @ViewBuilder
    private var locationActions: some View {
        Button {
            Task {
                await viewModel.shareMyLocation(using: permissionManager)
            }
        } label: {
            HStack {
                if viewModel.isSharing {
                    ProgressView()
                        .tint(AppTheme.onAction)
                }
                Label(
                    viewModel.myLocationShare.sharingEnabled ? "Обновить" : "Поделиться",
                    systemImage: "location.fill"
                )
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(
            LiquidGlassProminentButtonStyle(
                tint: AppTheme.primary,
                secondaryTint: AppTheme.aqua
            )
        )
        .disabled(viewModel.isSharing)

        Button("Остановить") {
            Task {
                await viewModel.stopSharing(using: permissionManager)
            }
        }
        .buttonStyle(
            LiquidGlassSecondaryButtonStyle(
                tint: .white,
                secondaryTint: AppTheme.coral
            )
        )
        .disabled(!viewModel.myLocationShare.sharingEnabled || viewModel.isStoppingShare)
    }

    private func syncMapPosition() {
        mapPosition = .region(viewModel.region)
    }

    private var trackingStatusSymbol: String {
        switch viewModel.trackingStatus {
        case .active:
            return "location.fill"
        case .starting:
            return "location.circle"
        case .paused:
            return "pause.circle"
        case .authorizationDenied, .noActivePermission, .unavailable:
            return "location.slash"
        case .off:
            return "location"
        }
    }

    private var trackingStatusTint: Color {
        switch viewModel.trackingStatus {
        case .active:
            return AppTheme.mint
        case .starting:
            return AppTheme.primary
        case .authorizationDenied, .noActivePermission, .unavailable:
            return AppTheme.coral
        case .off, .paused:
            return .secondary
        }
    }

    static func formattedTimestamp(_ value: String) -> String {
        guard let date = ISO8601DateFormatter.flexible.date(from: value) else {
            return "Обновлено недавно"
        }

        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct MapRegionKey: Equatable {
    let latitude: CLLocationDegrees
    let longitude: CLLocationDegrees
    let latitudeDelta: CLLocationDegrees
    let longitudeDelta: CLLocationDegrees

    init(_ region: MKCoordinateRegion) {
        latitude = region.center.latitude
        longitude = region.center.longitude
        latitudeDelta = region.span.latitudeDelta
        longitudeDelta = region.span.longitudeDelta
    }
}
