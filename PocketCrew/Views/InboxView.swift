import SwiftUI
import UIKit

private enum InboxFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case needsYou = "等你回复"
    case running = "运行中"
    case completed = "已完成"

    var id: String { rawValue }

    func includes(_ status: AgentStatus) -> Bool {
        switch self {
        case .all: true
        case .needsYou: status == .needsYou
        case .running: status == .running
        case .completed: status == .completed
        }
    }
}

struct InboxView: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onSwitchToHostsTab: () -> Void = {}

    @State private var filter: InboxFilter = .all
    @State private var selectedWorkspaceID: String? = nil
    @State private var query = ""
    @State private var showingLaunchAgent = false
    @State private var showingQRScanner = false
    @State private var navigationPath: [UUID] = []
    @State private var pendingCloseSession: AgentSession?

    private var visibleSessions: [AgentSession] {
        inbox.sessions
            .filter { filter.includes($0.status) }
            .filter { session in
                guard let selectedWorkspaceID else { return true }
                return session.workspaceID == selectedWorkspaceID
            }
            .filter { session in
                query.isEmpty || [session.title, session.repository, session.agent, session.computer, session.branch, session.workspaceLabel ?? ""]
                    .contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .sorted { lhs, rhs in
                if lhs.status == .needsYou && rhs.status != .needsYou { return true }
                if rhs.status == .needsYou && lhs.status != .needsYou { return false }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    private func count(for option: InboxFilter) -> Int {
        inbox.sessions.filter { option.includes($0.status) }.count
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if !inbox.isLive {
                    disconnectedView
                } else {
                    connectedListView
                }
            }
            .background(PocketPalette.canvas.ignoresSafeArea())
            .navigationTitle("会话")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    hostSwitcherMenu
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if inbox.isLive && inbox.canOpenRemoteScreen {
                        Button {
                            PocketHaptics.impact(.light)
                            Task { await inbox.openRemoteScreen() }
                        } label: {
                            Image(systemName: "display")
                        }
                        .accessibilityLabel("打开远程屏幕")
                    }

                    if inbox.isLive && inbox.supportsAgentManagement {
                        Button {
                            PocketHaptics.impact(.light)
                            showingLaunchAgent = true
                        } label: {
                            Image(systemName: "plus")
                                .fontWeight(.semibold)
                        }
                        .accessibilityLabel("新建 Agent")
                    } else if !inbox.isLive {
                        Button {
                            PocketHaptics.impact(.light)
                            showingQRScanner = true
                        } label: {
                            Image(systemName: "qrcode.viewfinder")
                        }
                        .accessibilityLabel("扫码配对电脑")
                    }
                }
            }
            .sheet(isPresented: $showingLaunchAgent) {
                LaunchAgentSheet { createdSessionID in
                    if let createdSessionID {
                        navigationPath.append(createdSessionID)
                    }
                }
                .environmentObject(inbox)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showingQRScanner) {
                QRCodeScannerSheet { scannedCode in
                    Task { await inbox.pairAndConnect(from: scannedCode) }
                }
            }
            .navigationDestination(for: UUID.self) { sessionID in
                SessionDetailView(sessionID: sessionID)
            }
            .alert(
                "关闭此 Agent？",
                isPresented: Binding(
                    get: { pendingCloseSession != nil },
                    set: { if !$0 { pendingCloseSession = nil } }
                ),
                presenting: pendingCloseSession
            ) { session in
                Button("取消", role: .cancel) { pendingCloseSession = nil }
                Button("确认关闭", role: .destructive) {
                    let targetID = session.id
                    pendingCloseSession = nil
                    Task { _ = await inbox.closeSession(id: targetID) }
                }
            } message: { session in
                Text("将关闭电脑 Herdr 中的面板「\(session.title)」，未保存的终端进程会随之结束。")
            }
            .onChange(of: inbox.workspaces) { _, latest in
                if let selectedWorkspaceID, !latest.contains(where: { $0.workspaceID == selectedWorkspaceID }) {
                    self.selectedWorkspaceID = nil
                }
            }
            #if DEBUG
            .onChange(of: inbox.sessions.count) { _, _ in
                if ProcessInfo.processInfo.arguments.contains("--debug-open-first-session"),
                   navigationPath.isEmpty,
                   let first = inbox.sessions.first {
                    navigationPath.append(first.id)
                }
            }
            #endif
        }
    }

    // MARK: - Host Switcher Pill

    private var hostSwitcherMenu: some View {
        Menu {
            if let active = inbox.activeProfile, inbox.isLive {
                Section("当前连接：\(active.name)") {
                    if inbox.canOpenRemoteScreen {
                        Button {
                            Task { await inbox.openRemoteScreen() }
                        } label: {
                            Label("打开远程桌面", systemImage: "display")
                        }
                    }
                    Button {
                        Task { await inbox.refreshSessions(silent: false) }
                    } label: {
                        Label("立即刷新会话", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        Task { await inbox.disconnect() }
                    } label: {
                        Label("断开连接", systemImage: "bolt.slash")
                    }
                }
            }

            if !inbox.savedProfiles.isEmpty {
                Section("切换电脑") {
                    ForEach(inbox.savedProfiles) { profile in
                        Button {
                            Task { await inbox.connect(to: profile) }
                        } label: {
                            Label(
                                profile.name,
                                systemImage: profile.id == inbox.activeProfile?.id && inbox.isLive
                                    ? "checkmark.circle.fill"
                                    : "desktopcomputer"
                            )
                        }
                    }
                }
            }

            Section {
                Button {
                    showingQRScanner = true
                } label: {
                    Label("扫码配对新电脑", systemImage: "qrcode.viewfinder")
                }
                Button {
                    onSwitchToHostsTab()
                } label: {
                    Label("管理电脑与诊断", systemImage: "slider.horizontal.3")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
                Text(hostPillTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PocketPalette.muted)
            }
            .padding(.horizontal, 4)
        }
    }

    private var statusDotColor: Color {
        switch inbox.connectionState {
        case .connected:
            return inbox.lastRefreshError == nil ? PocketPalette.success : PocketPalette.amber
        case .connecting:
            return PocketPalette.amber
        case .failed:
            return PocketPalette.danger
        case .disconnected:
            return PocketPalette.muted.opacity(0.6)
        }
    }

    private var hostPillTitle: String {
        switch inbox.connectionState {
        case .connected(let hostName, _, _):
            return inbox.isReconnecting ? "重连中…" : hostName
        case .connecting(let hostName):
            return "连接 \(hostName)…"
        case .failed(let hostName, _):
            return "\(hostName) 断开"
        case .disconnected:
            return "未连接"
        }
    }

    // MARK: - Connected List

    private var connectedListView: some View {
        List {
            // Compact status header + filters
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    connectionStatusStrip

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(InboxFilter.allCases) { option in
                                filterChip(option)
                            }
                        }
                    }

                    if inbox.workspaces.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                workspaceChip(id: nil, label: "全部工作区")
                                ForEach(inbox.workspaces) { ws in
                                    workspaceChip(id: ws.workspaceID, label: ws.displayLabel)
                                }
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 10, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if visibleSessions.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(
                            inbox.sessions.isEmpty ? "电脑上暂无活跃 Agent" : "没有匹配的会话",
                            systemImage: inbox.sessions.isEmpty ? "tray" : "magnifyingglass"
                        )
                    } description: {
                        Text(
                            inbox.sessions.isEmpty
                                ? "点右上角 + 可直接选目录启动 Codex、Claude Code 或 Antigravity。"
                                : "尝试切换筛选状态或清空搜索关键词。"
                        )
                    } actions: {
                        if inbox.sessions.isEmpty && inbox.supportsAgentManagement {
                            Button {
                                showingLaunchAgent = true
                            } label: {
                                Label("在电脑上启动 Agent", systemImage: "plus")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PocketPalette.accent)
                        }
                    }
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(visibleSessions) { session in
                        ZStack {
                            NavigationLink(value: session.id) {
                                EmptyView()
                            }
                            .opacity(0)
                            SessionCard(session: session, compact: false)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if inbox.supportsFocusAgent {
                                Button {
                                    PocketHaptics.impact(.light)
                                    Task { await inbox.focusSession(id: session.id) }
                                } label: {
                                    Label("电脑聚焦", systemImage: "scope")
                                }
                                .tint(PocketPalette.accent)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if inbox.supportsCloseAgent {
                                Button(role: .destructive) {
                                    pendingCloseSession = session
                                } label: {
                                    Label("关闭", systemImage: "xmark.circle")
                                }
                            }
                            Button {
                                PocketHaptics.impact(.medium)
                                Task { await inbox.interruptSession(id: session.id) }
                            } label: {
                                Label("中断", systemImage: "stop.circle")
                            }
                            .tint(PocketPalette.amber)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索 Agent、仓库或分支")
        .refreshable {
            await inbox.refreshSessions(silent: false)
        }
    }

    private var connectionStatusStrip: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(inbox.isRealtimeConnected ? PocketPalette.success : PocketPalette.accent)
                    .frame(width: 7, height: 7)
                Text(inbox.isRealtimeConnected ? "实时推送中" : inbox.activeBackendTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                (inbox.isRealtimeConnected ? PocketPalette.success : PocketPalette.accent).opacity(0.12),
                in: Capsule()
            )

            if let err = inbox.lastRefreshError {
                Text("同步异常：\(err)")
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.amber)
                    .lineLimit(1)
            } else if let synced = inbox.lastSyncedAt {
                Text("更新于 \(synced, style: .relative)")
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text("\(visibleSessions.count) 个会话")
                .font(.caption2.weight(.medium))
                .foregroundStyle(PocketPalette.muted)
        }
    }

    private func filterChip(_ option: InboxFilter) -> some View {
        let selected = filter == option
        let num = count(for: option)
        return Button {
            PocketHaptics.selection()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                filter = option
            }
        } label: {
            HStack(spacing: 5) {
                Text(option.rawValue)
                    .font(.subheadline.weight(.semibold))
                if num > 0 {
                    Text("\(num)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            selected ? Color.white.opacity(0.22) : PocketPalette.line.opacity(0.75),
                            in: Capsule()
                        )
                }
            }
            .foregroundStyle(selected ? .white : PocketPalette.ink)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(selected ? PocketPalette.accent : PocketPalette.card, in: Capsule())
            .overlay {
                Capsule().strokeBorder(selected ? .clear : PocketPalette.line, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func workspaceChip(id: String?, label: String) -> some View {
        let isSelected = selectedWorkspaceID == id
        return Button {
            PocketHaptics.selection()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                selectedWorkspaceID = id
            }
        } label: {
            Label(label, systemImage: id == nil ? "square.stack.3d.up" : "folder")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? PocketPalette.accent : PocketPalette.muted)
                .padding(.horizontal, 11)
                .frame(height: 29)
                .background(
                    isSelected ? PocketPalette.accent.opacity(0.14) : PocketPalette.surface,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Clean Disconnected Onboarding

    private var disconnectedView: some View {
        ScrollView {
            VStack(spacing: 18) {
                if case .connecting(let hostName) = inbox.connectionState {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("正在连接 \(hostName)…")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PocketPalette.ink)
                            Text("正在建立 SSH 加密通道与后台伴侣实时流")
                                .font(.caption)
                                .foregroundStyle(PocketPalette.muted)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(PocketPalette.line, lineWidth: 1)
                    }
                } else if case .failed(let hostName, let msg) = inbox.connectionState {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(PocketPalette.amber)
                            Text("连接 \(hostName) 失败")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PocketPalette.ink)
                            Spacer()
                            Button("重试") {
                                Task { await inbox.reconnectActiveHost() }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(PocketPalette.accent)
                        }
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(PocketPalette.muted)
                    }
                    .padding(16)
                    .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(PocketPalette.amber.opacity(0.45), lineWidth: 1)
                    }
                }

                // Primary onboarding card
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(
                                LinearGradient(
                                    colors: [PocketPalette.accent, PocketPalette.accent.opacity(0.75)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        VStack(alignment: .leading, spacing: 3) {
                            Text("连接你的电脑")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(PocketPalette.ink)
                            Text("直连 Mac / Windows 上的 Herdr 与后台伴侣，无云端中转")
                                .font(.caption)
                                .foregroundStyle(PocketPalette.muted)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            PocketHaptics.impact(.medium)
                            showingQRScanner = true
                        } label: {
                            Label("扫码配对", systemImage: "qrcode.viewfinder")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let raw = UIPasteboard.general.string ?? ""
                            Task { await inbox.pairAndConnect(from: raw) }
                        } label: {
                            Label("粘贴配对码", systemImage: "doc.on.clipboard")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PocketPalette.accent)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(PocketPalette.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(PocketPalette.line, lineWidth: 1)
                }

                // Saved hosts quick connect
                if !inbox.savedProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("已保存的电脑")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PocketPalette.ink)
                            Spacer()
                            Button("全部管理") {
                                onSwitchToHostsTab()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PocketPalette.accent)
                        }

                        ForEach(inbox.savedProfiles) { profile in
                            Button {
                                PocketHaptics.impact(.light)
                                Task { await inbox.connect(to: profile) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: profile.remoteShell == .powerShell ? "pc" : "laptopcomputer")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(PocketPalette.accent)
                                        .frame(width: 38, height: 38)
                                        .background(PocketPalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(profile.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(PocketPalette.ink)
                                            if profile.companion.enabled {
                                                Text("实时伴侣")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(PocketPalette.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(PocketPalette.accent.opacity(0.12), in: Capsule())
                                            }
                                        }
                                        Text("\(profile.username)@\(profile.hostname):\(profile.port)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(PocketPalette.muted)
                                    }
                                    Spacer()
                                    Text("连接")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(PocketPalette.accent, in: Capsule())
                                }
                                .padding(13)
                                .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(PocketPalette.line, lineWidth: 1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Host companion quick setup guide
                VStack(alignment: .leading, spacing: 10) {
                    Label("在电脑上启动后台伴侣并出码", systemImage: "terminal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PocketPalette.ink)
                    hostCommandRow(title: "macOS", command: "bash scripts/setup-host-macos.sh")
                    hostCommandRow(title: "Windows", command: "powershell -ExecutionPolicy Bypass -File scripts\\setup-host-windows.ps1")
                }
                .padding(16)
                .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(PocketPalette.line, lineWidth: 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
    }

    private func hostCommandRow(title: String, command: String) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(PocketPalette.muted)
                Text(command)
                    .font(.caption2.monospaced())
                    .foregroundStyle(PocketPalette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = command
                inbox.showToast("已复制 \(title) 启动命令", style: .success)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.accent)
                    .padding(7)
                    .background(PocketPalette.accent.opacity(0.11), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(PocketPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SessionCard: View {
    let session: AgentSession
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            HStack(alignment: .top, spacing: 11) {
                AgentMark(agent: session.agent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(1)
                    Text("\(session.agent) · \(session.repository)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    StatusBadge(status: session.status, rawWord: session.rawStatusWord)
                    Text(session.updatedAt, style: .relative)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                }
            }

            if !compact {
                Text(session.summary)
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.ink.opacity(0.84))
                    .lineSpacing(2)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 6) {
                if let addr = session.terminalAddress, session.branch == addr {
                    Label(addr, systemImage: "terminal")
                        .lineLimit(1)
                } else {
                    Label(session.branch, systemImage: "arrow.branch")
                        .lineLimit(1)
                }
                if let ws = session.workspaceLabel, !ws.isEmpty {
                    Text("·")
                    Label(ws, systemImage: "square.stack.3d.up")
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(session.computer)
                    .lineLimit(1)
            }
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(PocketPalette.muted)
        }
        .padding(compact ? 12 : 15)
        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    session.status == .needsYou ? PocketPalette.amber.opacity(0.45) : PocketPalette.line,
                    lineWidth: session.status == .needsYou ? 1.5 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct AgentMark: View {
    let agent: String
    private var lower: String { agent.lowercased() }
    private var isClaude: Bool { lower.contains("claude") }
    private var isAntigravity: Bool { lower == "agy" || lower.contains("antigravity") }
    private var symbol: String {
        if isClaude { return "sparkle" }
        if isAntigravity { return "atom" }
        return "chevron.left.forwardslash.chevron.right"
    }
    private var color: Color {
        if isClaude { return PocketPalette.violet }
        if isAntigravity { return PocketPalette.amber }
        return PocketPalette.accent
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 40, height: 40)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct StatusBadge: View {
    let status: AgentStatus
    var rawWord: String? = nil

    private var displayTitle: String {
        if let rawWord, !rawWord.isEmpty, rawWord.lowercased() != status.rawValue.lowercased() {
            return "\(status.localizedTitle)"
        }
        return status.localizedTitle
    }

    var body: some View {
        Label(displayTitle, systemImage: status.symbol)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(status.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(status.color.opacity(0.12), in: .capsule)
            .lineLimit(1)
            .accessibilityLabel("状态：\(displayTitle)")
    }
}

extension AgentStatus {
    var localizedTitle: String {
        switch self {
        case .needsYou: "待你处理"
        case .running: "运行中"
        case .completed: "已完成"
        case .idle: "已暂停"
        case .unknown: "状态未知"
        }
    }
}
