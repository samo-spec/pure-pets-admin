//
//  PPSessionRestorationGatewayView.swift
//  PurePetsAdmin
//
//  Category-Defining Sovereign Security Gateway (NextGen V6)
//  Reinvented from absolute first principles for iOS & iPad separately:
//  - iPhone: Tactical Security Vault with kinetic orbital radar & dynamic telemetry stages.
//  - iPad: Desktop-class Spatial Command Gateway with gyroscopic core & live verification matrix.
//

import SwiftUI
import UIKit
import Network

// MARK: - Autonomous Network Reachability Monitor

@MainActor
final class NetworkReachabilityMonitor: ObservableObject {
    static let shared = NetworkReachabilityMonitor()

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var hasReceivedPath = false
    @Published private(set) var isCellular: Bool = false

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.purepets.admin.networkReachabilityMonitor", qos: .utility)

    init() {
        let monitor = NWPathMonitor()
        self.monitor = monitor

        monitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            let cellular = path.usesInterfaceType(.cellular)
            Task { @MainActor in
                guard let self else { return }
                self.hasReceivedPath = true
                if self.isConnected != connected || self.isCellular != cellular {
                    self.isConnected = connected
                    self.isCellular = cellular
                }
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}

// MARK: - Secure session recovery
// The only progress source is AdminSessionStore, not elapsed animation time.
struct PPSessionRestorationGatewayView: View {
    @ObservedObject var sessionStore: AdminSessionStore
    @ObservedObject private var networkMonitor = NetworkReachabilityMonitor.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var wasOffline = false
    @State private var reconnectTask: Task<Void, Never>?

    private var offline: Bool { networkMonitor.hasReceivedPath && !networkMonitor.isConnected }
    private var failure: String? {
        if offline { return Language.get("StatusNetworkError", alter: nil) }
        return sessionStore.restoreError
    }
    private var busy: Bool { sessionStore.restoreInFlight || sessionStore.isSigningOut }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    brandHeader
                    statusPanel
                    actions
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: 460)
                .frame(minHeight: proxy.size.height, alignment: .center)
                .frame(maxWidth: .infinity)
            }
            .background(AdminEntryCanvas())
        }
        .onAppear { wasOffline = offline }
        .onDisappear { reconnectTask?.cancel(); reconnectTask = nil }
        .onChange(of: offline) { isOffline in
            reconnectTask?.cancel()
            if isOffline {
                wasOffline = true
            } else if wasOffline, networkMonitor.hasReceivedPath {
                wasOffline = false
                reconnectTask = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                    guard !Task.isCancelled, !offline, !busy, sessionStore.restoreError != nil else { return }
                    sessionStore.restoreCurrentSession()
                }
            }
        }
    }

    // SOV11: one quiet seal; status comes only from the real session store.
    private var brandHeader: some View {
        VStack(alignment: .center, spacing: 8) {
            AdminEntrySeal(diameter: dynamicTypeSize.isAccessibilitySize ? 94 : 136)
            Text(Language.get("StaffLogin_Brand", alter: nil))
                .font(AdminType.subheadlineBold)
                .foregroundStyle(AdminSurface.primary)
            Text(Language.get("AdminSession_Title", alter: nil))
                .font(AdminType.title)
                .foregroundStyle(AdminSurface.primaryText)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text(Language.get("AdminSession_Description", alter: nil))
                .font(AdminType.callout)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var statusPanel: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 12) {
                if busy && !offline {
                    ProgressView()
                        .tint(AdminSurface.primary)
                        .frame(width: 44, height: 44)
                        .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: offline ? "wifi.slash" : "lock.shield")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(failure == nil ? AdminSurface.primary : Color(uiColor: .ppWarning))
                        .frame(width: 44, height: 44)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(Language.get(sessionStore.isSigningOut ? "AdminSession_SigningOut" : failure != nil ? "AdminSession_VerificationPaused" : "AdminSession_Verifying", alter: nil))
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                    Text(failure ?? Language.get("AdminSession_Wait", alter: nil))
                        .font(AdminType.callout)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Rectangle().fill(AdminSurface.borderSubtle.opacity(0.55)).frame(height: 1).accessibilityHidden(true)
            Label(Language.get(!networkMonitor.hasReceivedPath ? "AdminSession_CheckingNetwork" : offline ? "CommandCenter_Network_Offline" : "AdminSession_NetworkAvailable", alter: nil),
                  systemImage: offline ? "wifi.slash" : "network")
                .font(AdminType.footnote)
                .foregroundStyle(AdminSurface.secondaryText)
            if offline {
                Text(Language.get("Restoring_Network_Monitoring_AutoRetry", alter: nil))
                    .font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
            if let reference = sessionStore.restoreDiagnostic, failure != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Language.get("AdminSession_Diagnostic", alter: nil))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.secondaryText)
                    Text(verbatim: reference)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(AdminSurface.primaryText)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(AdminSurface.borderSubtle.opacity(0.55), lineWidth: 0.7).allowsHitTesting(false))
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if failure != nil || !busy {
                Button {
                    reconnectTask?.cancel()
                    sessionStore.restoreCurrentSession()
                } label: {
                    Label(Language.get("Retry", alter: nil), systemImage: "arrow.clockwise")
                        .font(AdminType.calloutBold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(AdminSurface.primary.opacity(busy || offline ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .disabled(busy || offline)
            }
            Button {
                reconnectTask?.cancel()
                sessionStore.signOut()
            } label: {
                Text(Language.get("SignOut_To_Login", alter: nil))
                    .font(AdminType.calloutBold)
                    .foregroundStyle(AdminSurface.primary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(sessionStore.isSigningOut)
        }
    }
}
