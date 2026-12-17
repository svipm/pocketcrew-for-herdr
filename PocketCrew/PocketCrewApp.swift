import SwiftUI

@main
struct PocketCrewApp: App {
    @StateObject private var inbox = InboxStore()
    @StateObject private var settings = AppSettingsStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootTabView()
                    .environmentObject(inbox)
                    .environmentObject(settings)

                if settings.appLockEnabled && settings.isLocked {
                    AppLockOverlayView()
                        .environmentObject(settings)
                        .transition(.opacity)
                        .zIndex(100)
                }
            }
            .toastOverlay(toast: $inbox.toast)
            .tint(PocketPalette.accent)
            .preferredColorScheme(settings.appearance.colorScheme)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .onOpenURL { url in
                guard url.scheme?.lowercased() == "pocketcrew" else { return }
                Task { await inbox.pairAndConnect(from: url.absoluteString) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    settings.lockIfEnabled()
                }
            }
        }
    }
}

private struct AppLockOverlayView: View {
    @EnvironmentObject private var settings: AppSettingsStore
    @State private var isAuthenticating = false

    var body: some View {
        ZStack {
            PocketPalette.canvas.ignoresSafeArea()
            VStack(spacing: 22) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 88, height: 88)
                    .background(
                        LinearGradient(
                            colors: [PocketPalette.accent, PocketPalette.accent.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                    )
                    .shadow(color: PocketPalette.accent.opacity(0.28), radius: 18, y: 8)

                VStack(spacing: 6) {
                    Text("PocketCrew 已锁定")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(PocketPalette.ink)
                    Text("使用 \(settings.biometryDisplayName) 解锁以访问 SSH 凭据与远程 Agent")
                        .font(.subheadline)
                        .foregroundStyle(PocketPalette.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Button {
                    triggerUnlock()
                } label: {
                    HStack(spacing: 8) {
                        if isAuthenticating {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "faceid")
                        }
                        Text("使用 \(settings.biometryDisplayName) 解锁")
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .frame(height: 48)
                    .background(PocketPalette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isAuthenticating)
            }
        }
        .task {
            triggerUnlock()
        }
    }

    private func triggerUnlock() {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        Task {
            _ = await settings.authenticate(reason: "解锁 PocketCrew 以管理电脑与 Agent")
            isAuthenticating = false
        }
    }
}
