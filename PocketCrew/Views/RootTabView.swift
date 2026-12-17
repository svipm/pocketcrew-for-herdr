import SwiftUI

enum PocketTab: Hashable {
    case sessions
    case hosts
    case settings
}

struct RootTabView: View {
    @EnvironmentObject private var inbox: InboxStore
    @EnvironmentObject private var settings: AppSettingsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: PocketTab = .sessions

    private var waitingBadgeCount: Int {
        inbox.sessions.filter { $0.status == .needsYou }.count
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("会话", systemImage: "bubble.left.and.text.bubble.right.fill", value: PocketTab.sessions) {
                InboxView(onSwitchToHostsTab: { selectedTab = .hosts })
            }
            .badge(waitingBadgeCount)

            Tab("电脑", systemImage: "desktopcomputer", value: PocketTab.hosts) {
                HostsTabView(onOpenSessions: { selectedTab = .sessions })
            }

            Tab("设置", systemImage: "gearshape.fill", value: PocketTab.settings) {
                SettingsView()
            }
        }
        .tint(PocketPalette.accent)
        .sheet(item: $inbox.pendingHostKeyApproval) { approval in
            HostKeyApprovalSheet(
                approval: approval,
                onApprove: { Task { await inbox.approveHostKeyAndConnect(approval) } },
                onCancel: { inbox.rejectHostKeyApproval() }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $inbox.activeRemoteScreen) { screen in
            RemoteDesktopView(session: screen) {
                Task { await inbox.closeRemoteScreen() }
            }
        }
        .alert("提示", isPresented: noticeIsPresented) {
            Button("知道了", role: .cancel) { inbox.dismissNotice() }
        } message: {
            Text(inbox.notice ?? "")
        }
        .task {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--debug-tab-hosts") { selectedTab = .hosts }
            else if args.contains("--debug-tab-settings") { selectedTab = .settings }
            #endif
            await inbox.loadSavedProfiles(autoConnectIfPossible: true)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if inbox.isLive {
                await inbox.reconnectActiveHostIfNeeded()
                await inbox.refreshSessions(silent: true)
            }
            while !Task.isCancelled {
                let interval = inbox.isRealtimeConnected ? 30 : 10
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                if Task.isCancelled { return }
                if inbox.isLive {
                    await inbox.refreshSessions(silent: true)
                }
            }
        }
    }

    private var noticeIsPresented: Binding<Bool> {
        Binding(get: { inbox.notice != nil }, set: { if !$0 { inbox.dismissNotice() } })
    }
}

struct HostKeyApprovalSheet: View {
    let approval: PendingHostKeyApproval
    let onApprove: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "key.viewfinder")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(PocketPalette.accent)
                        .frame(width: 48, height: 48)
                        .background(PocketPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("确认 SSH 主机指纹")
                            .font(.headline)
                            .foregroundStyle(PocketPalette.ink)
                        Text("\(approval.profile.name) · \(approval.profile.hostname):\(approval.profile.port)")
                            .font(.caption.monospaced())
                            .foregroundStyle(PocketPalette.muted)
                    }
                }

                Text("这是首次连接这台电脑。请在电脑上运行 `ssh-keygen -lf` 或 `pocketcrew-host doctor` 核对以下 SHA256 指纹一致后再信任：")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.ink)

                Text(approval.fingerprint)
                    .font(.footnote.monospaced().weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PocketPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(PocketPalette.line, lineWidth: 1)
                    }

                Spacer()

                HStack(spacing: 12) {
                    Button("取消", role: .cancel, action: onCancel)
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.bordered)
                    Button("信任并连接", action: onApprove)
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.borderedProminent)
                        .tint(PocketPalette.accent)
                }
            }
            .padding(20)
            .navigationTitle("安全验证")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
