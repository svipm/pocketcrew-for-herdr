import SwiftUI
import UIKit

private enum SessionDetailTab: String, CaseIterable, Identifiable {
    case terminal = "实时终端"
    case timeline = "对话记录"
    case gitDiff = "代码改动"

    var id: String { rawValue }
}

struct SessionDetailView: View {
    @EnvironmentObject private var inbox: InboxStore
    @EnvironmentObject private var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let sessionID: UUID

    @State private var selectedTab: SessionDetailTab = .terminal
    @State private var wrapTerminalLines = true
    @State private var draft = ""
    @State private var isSending = false
    @State private var showingTerminal = false
    @State private var isRefreshingOutput = false
    @State private var confirmInterrupt = false
    @State private var confirmCloseAgent = false
    @State private var isClosingAgent = false
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""

    @State private var gitReport: HostGitStatusReport?
    @State private var isLoadingGit = false
    @State private var gitError: String?
    @State private var loadedGitCwd: String?

    @FocusState private var composerFocused: Bool

    private let terminalBottomID = "session-terminal-bottom-anchor"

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

    private var currentSession: AgentSession? {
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

    // MARK: - Tab 1: Live Terminal

    private func terminalTabView(_ session: AgentSession) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Label(
                        session.terminalAddress.map { "终端 \($0)" } ?? "实时终端",
                        systemImage: "terminal.fill"
                    )
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PocketPalette.terminalForeground.opacity(0.92))
                    .lineLimit(1)

                    Spacer()

                    Button {
                        PocketHaptics.selection()
                        wrapTerminalLines.toggle()
                    } label: {
                        Image(systemName: wrapTerminalLines ? "text.alignleft" : "arrow.left.and.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PocketPalette.terminalForeground.opacity(0.84))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(wrapTerminalLines ? "切换为横向滚动" : "切换为自动换行")

                    Button {
                        copyTerminalOutput(session.terminalText)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PocketPalette.terminalForeground.opacity(0.84))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制终端输出")

                    Button {
                        Task { await refreshLiveOutput(silent: false) }
                    } label: {
                        Group {
                            if isRefreshingOutput {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(PocketPalette.terminalForeground)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PocketPalette.terminalForeground.opacity(0.84))
                            }
                        }
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshingOutput)
                    .accessibilityLabel("刷新实时输出")

                    Button {
                        showingTerminal = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .bold))
                            Text("全屏")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(PocketPalette.terminalForeground)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(.white.opacity(0.04))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(.white.opacity(0.08))
                        .frame(height: 1)
                }

                ScrollViewReader { proxy in
                    ScrollView(wrapTerminalLines ? [.vertical] : [.vertical, .horizontal]) {
                        VStack(alignment: .leading, spacing: 0) {
                            ANSITerminalTextView(
                                rawText: session.terminalText,
                                fontSize: settings.terminalFontSize,
                                wrapLines: wrapTerminalLines
                            )
                            .equatable()
                            .padding(12)

                            Color.clear
                                .frame(height: 1)
                                .id(terminalBottomID)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable {
                        await refreshLiveOutput(silent: false)
                        await inbox.refreshSessions(silent: true)
                    }
                    .onAppear {
                        scrollTerminalToBottom(proxy, animated: false)
                    }
                    .onChange(of: session.terminalText) { _, _ in
                        scrollTerminalToBottom(proxy, animated: false)
                    }
                }
            }
            .background(PocketPalette.terminalBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.09), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            if session.isLiveSession && (!composerFocused || session.status == .needsYou) {
                quickKeyControlBar(session)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func scrollTerminalToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(terminalBottomID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(terminalBottomID, anchor: .bottom)
        }
    }

    private func quickKeyControlBar(_ session: AgentSession) -> some View {
        let isNeedsYou = session.status == .needsYou

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: isNeedsYou ? "hand.raised.fill" : "keyboard")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isNeedsYou ? PocketPalette.amber : PocketPalette.accent)
                Text(isNeedsYou ? "等待审批 / 交互确认 · 可直接发送按键" : "快捷终端按键")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if inbox.supportsInteractiveKeys {
                        ForEach([AgentLogicalKey.enter, .yes, .no, .arrowUp, .arrowDown, .tab, .escape]) { key in
                            let isPrimary = key == .enter || key == .yes
                            Button {
                                PocketHaptics.selection()
                                Task { await inbox.sendKeys([key], to: sessionID) }
                            } label: {
                                Text(key.label)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(isPrimary ? .white : PocketPalette.ink)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(
                                        isPrimary
                                            ? (isNeedsYou ? PocketPalette.amber : PocketPalette.accent)
                                            : PocketPalette.surface,
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(PocketPalette.line, lineWidth: isPrimary ? 0 : 1)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(key.accessibilityLabel)
                        }
                    }

                    Button {
                        PocketHaptics.impact(.medium)
                        confirmInterrupt = true
                    } label: {
                        Text("Ctrl+C")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(PocketPalette.danger)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(PocketPalette.danger.opacity(0.11), in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(PocketPalette.danger.opacity(0.24), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("发送中断信号 Ctrl+C")
                }
            }
        }
        .padding(11)
        .background(
            isNeedsYou ? PocketPalette.amber.opacity(0.08) : PocketPalette.card,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isNeedsYou ? PocketPalette.amber.opacity(0.45) : PocketPalette.line,
                    lineWidth: isNeedsYou ? 1.5 : 1
                )
        }
    }

    // MARK: - Tab 2: Conversation Timeline

    private func timelineTabView(_ session: AgentSession) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                if session.timeline.isEmpty {
                    ContentUnavailableView(
                        "暂无对话记录",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("在下方发送消息或操作终端后，记录会显示在这里。")
                    )
                    .padding(.top, 48)
                } else {
                    LazyVStack(spacing: 12) {
                        if session.isLiveSession && !session.timeline.contains(where: { $0.kind == .user || $0.kind == .agent }) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .foregroundStyle(PocketPalette.accent)
                                    Text("当前 Agent 摘要")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PocketPalette.muted)
                                    Spacer()
                                    Button("查看实时终端") {
                                        selectedTab = .terminal
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PocketPalette.accent)
                                }
                                Text(session.summary)
                                    .font(.subheadline)
                                    .foregroundStyle(PocketPalette.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text("在下方发送消息后会在此记录每轮对话，完整实时输出可在「实时终端」中查看。")
                                    .font(.caption2)
                                    .foregroundStyle(PocketPalette.muted)
                            }
                            .padding(14)
                            .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(PocketPalette.line, lineWidth: 1)
                            }
                        }

                        ForEach(session.timeline) { entry in
                            TimelineBubble(
                                entry: entry,
                                agent: session.agent,
                                onCopy: { text in
                                    UIPasteboard.general.string = text
                                    inbox.showToast("已复制对话内容", style: .success)
                                }
                            )
                            .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await refreshLiveOutput(silent: false)
                await inbox.refreshSessions(silent: true)
            }
            .onAppear {
                if let last = session.timeline.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
            .onChange(of: session.timeline.count) { _, _ in
                if let last = session.timeline.last {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Git Diff

    private func gitDiffTabView(_ session: AgentSession) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                if !inbox.supportsHostCompanion {
                    gitEmptyCard(
                        icon: "bolt.horizontal.circle",
                        title: "需要启用后台伴侣服务",
                        description: "代码改动预览依赖电脑上的 Host Companion。请在电脑运行 pocketcrew-host pair 后重新配对。"
                    )
                } else if session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                    gitEmptyCard(
                        icon: "folder.badge.questionmark",
                        title: "未检测到工作目录",
                        description: "当前会话未上报工作目录（cwd），无法获取 Git 状态和差异。"
                    )
                } else if isLoadingGit && gitReport == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(PocketPalette.accent)
                        Text("正在读取 Git 改动…")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(PocketPalette.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 56)
                } else if let gitError, gitReport == nil {
                    gitEmptyCard(
                        icon: "exclamationmark.triangle",
                        title: "读取代码改动失败",
                        description: gitError,
                        actionTitle: "重试"
                    ) {
                        Task { await loadGitStatus(force: true) }
                    }
                } else if let report = gitReport {
                    if !report.isGitRepo {
                        gitEmptyCard(
                            icon: "arrow.triangle.branch",
                            title: "当前目录不是 Git 仓库",
                            description: session.cwd ?? "该路径下未找到 .git 仓库。",
                            actionTitle: "重新检查"
                        ) {
                            Task { await loadGitStatus(force: true) }
                        }
                    } else {
                        gitSummaryCard(report, cwd: session.cwd)

                        if report.clean && report.files.isEmpty && report.diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            gitEmptyCard(
                                icon: "checkmark.seal.fill",
                                iconTint: PocketPalette.success,
                                title: "工作区很干净",
                                description: "当前分支暂无未提交的文件改动。"
                            )
                        } else {
                            if !report.files.isEmpty {
                                gitChangedFilesCard(report.files)
                            }

                            if !report.diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                gitUnifiedDiffCard(report)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await loadGitStatus(force: true)
        }
    }

    private func gitSummaryCard(_ report: HostGitStatusReport, cwd: String?) -> some View {
        HStack(spacing: 10) {
            Label(report.branch ?? "HEAD", systemImage: "arrow.triangle.branch")
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(PocketPalette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(PocketPalette.accent.opacity(0.12), in: Capsule())

            Text(report.changedCount > 0 ? "\(report.changedCount) 个文件有改动" : "无未提交改动")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PocketPalette.ink)

            Spacer()

            Button {
                Task { await loadGitStatus(force: true) }
            } label: {
                if isLoadingGit {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PocketPalette.muted)
                }
            }
            .buttonStyle(.plain)
            .disabled(isLoadingGit)
            .accessibilityLabel("刷新 Git 状态")
        }
        .padding(12)
        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PocketPalette.line, lineWidth: 1)
        }
        .contextMenu {
            if let root = report.repoRoot ?? cwd {
                Button {
                    UIPasteboard.general.string = root
                    inbox.showToast("已复制仓库路径", detail: root, style: .success)
                } label: {
                    Label("复制仓库路径", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private func gitChangedFilesCard(_ files: [HostGitChangedFile]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("变更文件")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PocketPalette.muted)
                Spacer()
                Text("\(files.count)")
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(PocketPalette.muted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(PocketPalette.surface.opacity(0.6))

            Divider().overlay(PocketPalette.line)

            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                HStack(spacing: 10) {
                    gitStatusBadge(for: file.code)
                    Text(file.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = file.path
                        inbox.showToast("已复制文件路径", detail: file.path, style: .success)
                    } label: {
                        Label("复制文件路径", systemImage: "doc.on.doc")
                    }
                }

                if index < files.count - 1 {
                    Divider()
                        .overlay(PocketPalette.line)
                        .padding(.leading, 48)
                }
            }
        }
        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PocketPalette.line, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func gitStatusBadge(for rawCode: String) -> some View {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayCode = code.isEmpty ? "M" : code
        let color: Color = {
            if displayCode == "??" { return PocketPalette.violet }
            if displayCode.contains("D") { return PocketPalette.danger }
            if displayCode.contains("A") { return PocketPalette.success }
            if displayCode.contains("M") { return PocketPalette.amber }
            return PocketPalette.accent
        }()

        return Text(displayCode)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .frame(minWidth: 26)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func gitUnifiedDiffCard(_ report: HostGitStatusReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("Unified Diff", systemImage: "doc.text.magnifyingglass")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PocketPalette.terminalForeground.opacity(0.92))

                if report.truncated {
                    Text("已截断")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PocketPalette.amber)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(PocketPalette.amber.opacity(0.16), in: Capsule())
                }

                Spacer()

                Button {
                    UIPasteboard.general.string = report.diff
                    inbox.showToast("已复制代码 Diff", style: .success)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                        Text("复制")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(PocketPalette.terminalForeground.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.white.opacity(0.04))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(.white.opacity(0.08))
                    .frame(height: 1)
            }

            UnifiedDiffView(
                diff: report.diff,
                fontSize: max(10.5, settings.terminalFontSize - 0.5)
            )
            .equatable()
        }
        .background(PocketPalette.terminalBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.09), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func gitEmptyCard(
        icon: String,
        iconTint: Color = PocketPalette.muted,
        title: String,
        description: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(iconTint)

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PocketPalette.ink)

            Text(description)
                .font(.caption)
                .foregroundStyle(PocketPalette.muted)
                .multilineTextAlignment(.center)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(PocketPalette.accent)
                    .controlSize(.small)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 20)
        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PocketPalette.line, lineWidth: 1)
        }
    }

    // MARK: - Composer

    private func composer(_ session: AgentSession) -> some View {
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending

        return VStack(spacing: 8) {
            if !composerFocused && !settings.quickPrompts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Array(settings.quickPrompts.enumerated()), id: \.offset) { _, prompt in
                            Button {
                                applyQuickPrompt(prompt)
                            } label: {
                                Text(prompt)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(PocketPalette.ink)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(PocketPalette.card, in: Capsule())
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(PocketPalette.line, lineWidth: 1)
                                    }
                            }
                            .buttonStyle(.plain)
                            .disabled(isSending)
                            .contextMenu {
                                Button {
                                    applyQuickPrompt(prompt)
                                } label: {
                                    Label("填入输入框", systemImage: "text.insert")
                                }
                                Button {
                                    sendDirectPrompt(prompt)
                                } label: {
                                    Label("立即发送", systemImage: "paperplane.fill")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("给智能体发送消息…", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .disabled(isSending)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(PocketPalette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(PocketPalette.line, lineWidth: 1)
                    }
                    .submitLabel(.send)
                    .onSubmit(send)

                Button(action: send) {
                    Group {
                        if isSending {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .glassEffect(
                        .regular.tint(canSend || isSending ? PocketPalette.accent : PocketPalette.muted),
                        in: .circle
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(isSending ? "正在发送消息" : "发送消息")
            }
            .padding(.horizontal, 12)

            if !composerFocused {
                Text(inbox.isLive ? "SSH 直连 \(session.computer) · 通过 \(inbox.activeBackendTitle) 发送" : "尚未连接到电脑")
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.muted)
                    .padding(.horizontal, 12)
            }
        }
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(PocketPalette.line)
                .frame(height: 1)
        }
    }

    // MARK: - Actions

    private func applyQuickPrompt(_ prompt: String) {
        PocketHaptics.selection()
        let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDraft.isEmpty {
            draft = prompt
        } else {
            draft = trimmedDraft + "\n" + prompt
        }
        composerFocused = true
    }

    private func sendDirectPrompt(_ prompt: String) {
        guard !isSending else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSending = true
        Task {
            let ok = await inbox.send(trimmed, to: sessionID)
            isSending = false
            if !ok && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft = trimmed
            }
        }
    }

    private func send() {
        guard !isSending else { return }
        let message = draft
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        isSending = true
        Task {
            let ok = await inbox.send(message, to: sessionID)
            isSending = false
            if ok {
                draft = ""
                composerFocused = false
            }
        }
    }

    private func copyTerminalOutput(_ rawText: String) {
        let plain = ANSITerminalParser.stripANSI(rawText)
        UIPasteboard.general.string = plain
        inbox.showToast("已复制终端输出", style: .success)
    }

    private func refreshLiveOutput(silent: Bool) async {
        guard !isRefreshingOutput else { return }
        isRefreshingOutput = true
        await inbox.refreshTerminalOutput(for: sessionID, lines: 160, silent: silent)
        isRefreshingOutput = false
    }

    private func loadGitStatus(force: Bool) async {
        guard inbox.supportsHostCompanion else { return }
        guard let cwd = currentSession?.cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty else {
            return
        }
        if !force, loadedGitCwd == cwd, gitReport != nil {
            return
        }
        guard !isLoadingGit else { return }

        isLoadingGit = true
        gitError = nil
        defer { isLoadingGit = false }

        do {
            let report = try await inbox.fetchGitStatus(at: cwd)
            gitReport = report
            loadedGitCwd = cwd
        } catch {
            gitError = error.localizedDescription
        }
    }
}

// MARK: - ANSI Terminal Text View

private struct ANSITerminalTextView: View, Equatable {
    let rawText: String
    let fontSize: Double
    var wrapLines: Bool = true

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rawText == rhs.rawText && lhs.fontSize == rhs.fontSize && lhs.wrapLines == rhs.wrapLines
    }

    var body: some View {
        let normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayText = trimmed.isEmpty ? "正在读取终端输出…" : normalized

        Text(ANSITerminalParser.parse(displayText, fontSize: CGFloat(fontSize)))
            .textSelection(.enabled)
            .fixedSize(horizontal: !wrapLines, vertical: true)
            .frame(maxWidth: wrapLines ? .infinity : nil, alignment: .leading)
    }
}

// MARK: - Unified Diff Renderer

private struct UnifiedDiffView: View, Equatable {
    let diff: String
    let fontSize: Double

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.diff == rhs.diff && lhs.fontSize == rhs.fontSize
    }

    private static let addedForeground = Color(red: 0.42, green: 0.91, blue: 0.68)
    private static let removedForeground = Color(red: 1.00, green: 0.48, blue: 0.48)
    private static let hunkForeground = Color(red: 0.46, green: 0.90, blue: 0.94)
    private static let headerForeground = Color(red: 0.78, green: 0.84, blue: 0.90)

    var body: some View {
        let lines = diff.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(1200)

        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, rawLine in
                    let line = String(rawLine)
                    let style = lineStyle(for: line)

                    Text(line.isEmpty ? " " : line)
                        .font(.system(size: CGFloat(fontSize), weight: style.isBold ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(style.foreground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 1.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(style.background)
                }
            }
            .padding(.vertical, 8)
            .textSelection(.enabled)
        }
    }

    private struct DiffLineStyle {
        let foreground: Color
        let background: Color
        let isBold: Bool
    }

    private func lineStyle(for line: String) -> DiffLineStyle {
        if line.hasPrefix("@@") {
            return DiffLineStyle(
                foreground: Self.hunkForeground,
                background: Self.hunkForeground.opacity(0.10),
                isBold: true
            )
        }
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff --git") || line.hasPrefix("index ") {
            return DiffLineStyle(
                foreground: Self.headerForeground,
                background: .white.opacity(0.05),
                isBold: true
            )
        }
        if line.hasPrefix("+") {
            return DiffLineStyle(
                foreground: Self.addedForeground,
                background: Self.addedForeground.opacity(0.11),
                isBold: false
            )
        }
        if line.hasPrefix("-") {
            return DiffLineStyle(
                foreground: Self.removedForeground,
                background: Self.removedForeground.opacity(0.11),
                isBold: false
            )
        }
        return DiffLineStyle(
            foreground: PocketPalette.terminalForeground.opacity(0.88),
            background: .clear,
            isBold: false
        )
    }
}

// MARK: - Timeline Bubble

private struct TimelineBubble: View {
    let entry: TimelineEntry
    let agent: String
    let onCopy: (String) -> Void

    var body: some View {
        switch entry.kind {
        case .system:
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                Text(entry.text)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(PocketPalette.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(PocketPalette.surface.opacity(0.8), in: Capsule())
            .frame(maxWidth: .infinity)
            .contextMenu {
                Button {
                    onCopy(entry.text)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
            }

        case .agent:
            HStack(alignment: .bottom, spacing: 8) {
                AgentMark(agent: agent)
                    .scaleEffect(0.76)
                    .frame(width: 31, height: 34)

                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.text)
                        .font(.body)
                        .foregroundStyle(PocketPalette.ink)
                        .textSelection(.enabled)

                    Text(entry.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
                .padding(13)
                .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(PocketPalette.line, lineWidth: 1)
                }
                .contextMenu {
                    Button {
                        onCopy(entry.text)
                    } label: {
                        Label("复制消息", systemImage: "doc.on.doc")
                    }
                }

                Spacer(minLength: 28)
            }

        case .user:
            HStack(alignment: .bottom) {
                Spacer(minLength: 45)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(entry.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)

                    Text(entry.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.78))
                }
                .padding(13)
                .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .contextMenu {
                    Button {
                        onCopy(entry.text)
                    } label: {
                        Label("复制消息", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }
}

// MARK: - Fullscreen Terminal Sheet

private struct TerminalSnapshotView: View {
    @EnvironmentObject private var inbox: InboxStore
    @EnvironmentObject private var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    let sessionID: UUID

    @State private var isLoading = false
    @State private var confirmInterrupt = false

    private let bottomAnchorID = "fullscreen-terminal-bottom-anchor"

    private var session: AgentSession? {
        inbox.session(id: sessionID)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 0) {
                            ANSITerminalTextView(
                                rawText: session?.terminalText ?? "",
                                fontSize: settings.terminalFontSize
                            )
                            .equatable()
                            .padding(16)

                            Color.clear
                                .frame(height: 1)
                                .id(bottomAnchorID)
                        }
                    }
                    .background(PocketPalette.terminalBackground)
                    .onAppear {
                        proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                    }
                    .onChange(of: session?.terminalText) { _, _ in
                        proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                    }
                }

                if inbox.isLive && inbox.supportsInteractiveKeys {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([AgentLogicalKey.enter, .yes, .no, .arrowUp, .arrowDown, .tab, .escape]) { key in
                                Button {
                                    PocketHaptics.selection()
                                    Task {
                                        await inbox.sendKeys([key], to: sessionID)
                                        await refresh()
                                    }
                                } label: {
                                    Text(key.label)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .foregroundStyle(PocketPalette.terminalForeground)
                                        .padding(.horizontal, 12)
                                        .frame(height: 32)
                                        .background(.white.opacity(0.14), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(key.accessibilityLabel)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .background(PocketPalette.terminalBackground.opacity(0.95))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(.white.opacity(0.10))
                            .frame(height: 1)
                    }
                }
            }
            .navigationTitle(session?.terminalAddress.map { "终端 \($0)" } ?? "终端预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if inbox.isLive {
                        Button {
                            Task { await refresh() }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .disabled(isLoading)
                        .accessibilityLabel("刷新终端输出")

                        Button(role: .destructive) {
                            confirmInterrupt = true
                        } label: {
                            Text("Ctrl+C")
                                .font(.caption.monospaced().weight(.semibold))
                        }
                        .accessibilityLabel("发送中断信号")
                    }

                    Button {
                        let plain = ANSITerminalParser.stripANSI(session?.terminalText ?? "")
                        UIPasteboard.general.string = plain
                        inbox.showToast("已复制终端输出", style: .success)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel("复制终端输出")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                if inbox.isLive {
                    await refresh()
                }
            }
            .alert("发送中断信号？", isPresented: $confirmInterrupt) {
                Button("取消", role: .cancel) {}
                Button("发送 Ctrl+C", role: .destructive) {
                    Task {
                        await inbox.interruptSession(id: sessionID)
                        await refresh()
                    }
                }
            } message: {
                Text("将向该远程终端发送 Ctrl+C，可能中止正在运行的任务。")
            }
        }
    }

    private func refresh() async {
        isLoading = true
        await inbox.refreshTerminalOutput(for: sessionID)
        isLoading = false
    }
}
