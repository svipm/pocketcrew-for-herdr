import SwiftUI
import UIKit

enum SessionDetailTab: String, CaseIterable, Identifiable {
    case terminal = "实时终端"
    case timeline = "对话记录"
    case gitDiff = "代码改动"

    var id: String { rawValue }
}

struct SessionDetailView: View {
    @EnvironmentObject var inbox: InboxStore
    @EnvironmentObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let sessionID: UUID

    @State var selectedTab: SessionDetailTab = .terminal
    @State var wrapTerminalLines = true
    @State var draft = ""
    @State var isSending = false
    @State var showingTerminal = false
    @State private var showingFileBrowser = false
    @State var isRefreshingOutput = false
    @State var confirmInterrupt = false
    @State private var confirmCloseAgent = false
    @State private var isClosingAgent = false
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""

    @State var gitReport: HostGitStatusReport?
    @State var isLoadingGit = false
    @State var gitError: String?
    @State var loadedGitCwd: String?

    @FocusState var composerFocused: Bool

    let terminalBottomID = "session-terminal-bottom-anchor"

    private struct PollingKey: Equatable {
        let sessionID: UUID
        let isActive: Bool
        let isLive: Bool
        let isRealtimeConnected: Bool
    }

    private struct GitLoadKey: Equatable {
        let tab: SessionDetailTab
        let cwd: String?
        let supportsCompanion: Bool
    }

    private var pollingKey: PollingKey {
        PollingKey(
            sessionID: sessionID,
            isActive: scenePhase == .active,
            isLive: inbox.isLive,
            isRealtimeConnected: inbox.isRealtimeConnected
        )
    }

    var currentSession: AgentSession? {
        inbox.session(id: sessionID)
    }

    private var gitLoadKey: GitLoadKey {
        GitLoadKey(
            tab: selectedTab,
            cwd: currentSession?.cwd,
            supportsCompanion: inbox.supportsHostCompanion
        )
    }

    var body: some View {
        Group {
            if let session = currentSession {
                sessionWorkspace(session)
            } else {
                ContentUnavailableView(
                    "会话不可用",
                    systemImage: "questionmark.folder",
                    description: Text("该会话可能已被关闭或已断开连接。")
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(currentSession?.title ?? "会话")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(1)
                    Text(currentSession?.computer ?? "")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if let session = currentSession, session.isLiveSession {
                    Menu {
                        if inbox.supportsFocusAgent {
                            Button {
                                Task { await inbox.focusSession(id: sessionID) }
                            } label: {
                                Label("在电脑 Herdr 中聚焦", systemImage: "scope")
                            }
                        }

                        if inbox.supportsAgentManagement {
                            Button {
                                renameDraft = LaunchAgentRequest.isValidAgentName(session.title) ? session.title : ""
                                showingRenameAlert = true
                            } label: {
                                Label("重命名 Agent", systemImage: "pencil")
                            }
                        }

                        Button {
                            Task {
                                await refreshLiveOutput(silent: false)
                                await inbox.refreshSessions(silent: true)
                                if selectedTab == .gitDiff {
                                    await loadGitStatus(force: true)
                                }
                            }
                        } label: {
                            Label("立即刷新输出", systemImage: "arrow.clockwise")
                        }

                        if let cwd = session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty {
                            Button {
                                UIPasteboard.general.string = cwd
                                inbox.showToast("已复制工作目录", detail: cwd, style: .success)
                            } label: {
                                Label("复制工作目录", systemImage: "doc.on.doc")
                            }
                        }

                        Divider()

                        Button(role: .destructive) {
                            confirmInterrupt = true
                        } label: {
                            Label("发送 Ctrl+C 中断", systemImage: "stop.circle")
                        }

                        if inbox.supportsCloseAgent {
                            Button(role: .destructive) {
                                confirmCloseAgent = true
                            } label: {
                                Label("关闭 Agent", systemImage: "xmark.circle")
                            }
                            .disabled(isClosingAgent)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("Agent 操作菜单")
                }

                if inbox.canOpenRemoteScreen {
                    Button {
                        Task { await inbox.openRemoteScreen() }
                    } label: {
                        Image(systemName: "display")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("打开远程电脑屏幕")
                }

                if inbox.supportsHostCompanion {
                    Button { showingFileBrowser = true } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("浏览电脑文件")
                }

                Button { showingTerminal = true } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 15, weight: .semibold))
                }
                .accessibilityLabel("查看完整终端输出")
            }
        }
        .sheet(isPresented: $showingTerminal) {
            TerminalSnapshotView(sessionID: sessionID)
                .environmentObject(inbox)
                .environmentObject(settings)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingFileBrowser) {
            HostFileBrowserSheet(
                initialPath: currentSession?.cwd,
                onInsertPath: { insertedPath in
                    let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedDraft.isEmpty {
                        draft = insertedPath
                    } else {
                        draft = trimmedDraft + " " + insertedPath
                    }
                    composerFocused = true
                }
            )
            .environmentObject(inbox)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert(
            "会话正在运行",
            isPresented: forceSendAlertPresented,
            presenting: inbox.pendingForceSend
        ) { _ in
            Button("取消", role: .cancel) { inbox.cancelForceSend() }
            Button("仍要强制发送", role: .destructive) {
                Task { await inbox.confirmForceSend() }
            }
        } message: { pending in
            Text("Herdr Core 报告“\(pending.sessionTitle)”当前处于阻塞状态（\(pending.reason)）。确认要以 force 模式发送这条消息吗？")
        }
        .alert("发送中断信号？", isPresented: $confirmInterrupt) {
            Button("取消", role: .cancel) {}
            Button("发送 Ctrl+C", role: .destructive) {
                Task {
                    await inbox.interruptSession(id: sessionID)
                    await refreshLiveOutput(silent: true)
                }
            }
        } message: {
            Text("将向该远程终端发送 Ctrl+C，可能中止正在运行的任务。")
        }
        .alert("关闭 Agent？", isPresented: $confirmCloseAgent) {
            Button("取消", role: .cancel) {}
            Button("关闭 Agent", role: .destructive) {
                Task {
                    isClosingAgent = true
                    let closed = await inbox.closeSession(id: sessionID)
                    isClosingAgent = false
                    if closed {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("将关闭电脑上的远程会话“\(currentSession?.title ?? "Agent")”，未保存的终端状态可能会丢失。")
        }
        .alert("重命名 Agent", isPresented: $showingRenameAlert) {
            TextField("小写字母开头，如 codex-fix", text: $renameDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("保存") {
                let target = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !target.isEmpty else { return }
                Task { await inbox.renameSession(id: sessionID, to: target) }
            }
        } message: {
            Text("仅支持小写字母、数字、下划线和连字符（最长 32 位）。")
        }
        .task(id: sessionID) {
            await inbox.subscribeActiveSession(id: sessionID)
            guard inbox.isLive else { return }
            await refreshLiveOutput(silent: true)
        }
        .onDisappear {
            Task { await inbox.subscribeActiveSession(id: nil) }
        }
        .task(id: pollingKey) {
            guard pollingKey.isActive, pollingKey.isLive, !pollingKey.isRealtimeConnected else {
                return
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                if Task.isCancelled || inbox.isRealtimeConnected { return }
                await refreshLiveOutput(silent: true)
            }
        }
        .task(id: gitLoadKey) {
            guard selectedTab == .gitDiff else { return }
            await loadGitStatus(force: false)
        }
        .background(PocketPalette.canvas.ignoresSafeArea())
    }

    private var forceSendAlertPresented: Binding<Bool> {
        Binding(
            get: { inbox.pendingForceSend?.sessionID == sessionID },
            set: { if !$0 { inbox.cancelForceSend() } }
        )
    }

    // MARK: - Main Workspace Layout

    private func sessionWorkspace(_ session: AgentSession) -> some View {
        VStack(spacing: 0) {
            compactHeader(session)

            Picker("视图模式", selection: $selectedTab) {
                ForEach(SessionDetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(PocketPalette.canvas)

            Group {
                switch selectedTab {
                case .terminal:
                    terminalTabView(session)
                case .timeline:
                    timelineTabView(session)
                case .gitDiff:
                    gitDiffTabView(session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            composer(session)
        }
        .background(PocketPalette.canvas)
    }

    // MARK: - Compact Header

    private func compactHeader(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AgentMark(agent: session.agent)
                    .scaleEffect(0.86)
                    .frame(width: 37, height: 37)

                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        session.model.caseInsensitiveCompare(session.agent) == .orderedSame
                            ? session.agent
                            : "\(session.agent) · \(session.model)"
                    )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(1)

                    Text("\(session.repository) / \(session.branch)")
                        .font(.caption.monospaced())
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 5) {
                    StatusBadge(status: session.status, rawWord: session.rawStatusWord)
                    syncModeBadge
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(PocketPalette.card)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PocketPalette.line)
                .frame(height: 1)
        }
    }

    private var syncModeBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(inbox.isRealtimeConnected ? PocketPalette.success : PocketPalette.muted)
                .frame(width: 6, height: 6)
            Text(inbox.isRealtimeConnected ? "实时推送" : "自动同步")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(inbox.isRealtimeConnected ? PocketPalette.success : PocketPalette.muted)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            (inbox.isRealtimeConnected ? PocketPalette.success : PocketPalette.muted).opacity(0.11),
            in: Capsule()
        )
    }

}
