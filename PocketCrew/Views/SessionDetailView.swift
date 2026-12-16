import SwiftUI

struct SessionDetailView: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.scenePhase) private var scenePhase
    let sessionID: UUID

    @State private var draft = ""
    @State private var showingTerminal = false
    @State private var isRefreshingOutput = false
    @State private var confirmInterrupt = false
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""
    @FocusState private var composerFocused: Bool

    var body: some View {
        Group {
            if let session = inbox.session(id: sessionID) {
                conversation(session)
            } else {
                ContentUnavailableView("会话不可用", systemImage: "questionmark.folder")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(inbox.session(id: sessionID)?.title ?? "会话")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(inbox.session(id: sessionID)?.computer ?? "")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if inbox.supportsAgentManagement || inbox.supportsFocusAgent {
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
                                renameDraft = ""
                                showingRenameAlert = true
                            } label: {
                                Label("重命名 Agent", systemImage: "pencil")
                            }
                        }
                        Button {
                            Task {
                                await refreshLiveOutput(silent: false)
                                await inbox.refreshSessions(silent: true)
                            }
                        } label: {
                            Label("立即刷新输出", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            confirmInterrupt = true
                        } label: {
                            Label("发送 Ctrl+C 中断", systemImage: "stop.circle")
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
            guard inbox.isLive else { return }
            await refreshLiveOutput(silent: true)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, inbox.isLive else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                if Task.isCancelled { return }
                await refreshLiveOutput(silent: true)
            }
        }
        .background(PocketPalette.canvas.ignoresSafeArea())
    }

    private var forceSendAlertPresented: Binding<Bool> {
        Binding(
            get: { inbox.pendingForceSend?.sessionID == sessionID },
            set: { if !$0 { inbox.cancelForceSend() } }
        )
    }

    private func conversation(_ session: AgentSession) -> some View {
        VStack(spacing: 0) {
            sessionContext(session)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if session.isLiveSession {
                            liveOutputCard(session)
                        }
                        if session.isLiveSession && (session.status == .needsYou || inbox.supportsInteractiveKeys) {
                            quickKeyControlCard(session)
                        }
                        ForEach(session.timeline) { entry in
                            TimelineBubble(entry: entry, agent: session.agent)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                }
                .refreshable {
                    await refreshLiveOutput(silent: false)
                    await inbox.refreshSessions(silent: true)
                }
                .onChange(of: session.timeline.count) { _, _ in
                    if let last = session.timeline.last {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            composer(session)
        }
        .background(PocketPalette.canvas)
    }

    private func liveOutputCard(_ session: AgentSession) -> some View {
        let previewLines = session.terminalText
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .suffix(18)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("实时终端输出", systemImage: "terminal.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Button {
                    Task { await refreshLiveOutput(silent: false) }
                } label: {
                    if isRefreshingOutput {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .disabled(isRefreshingOutput)
                .accessibilityLabel("刷新实时输出")

                Button {
                    showingTerminal = true
                } label: {
                    Text("全屏")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Text(previewLines.isEmpty ? "正在读取终端输出…" : previewLines)
                .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                .foregroundStyle(Color(red: 0.86, green: 0.92, blue: 0.88))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(18)
        }
        .padding(14)
        .background(Color(red: 0.08, green: 0.11, blue: 0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
    }

    private func quickKeyControlCard(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: session.status == .needsYou ? "hand.raised.fill" : "keyboard")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(session.status == .needsYou ? PocketPalette.amber : PocketPalette.accent)
                Text(session.status == .needsYou ? "等待审批 / 交互确认 · 可直接发送按键" : "快捷终端按键")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if inbox.supportsInteractiveKeys {
                        ForEach([AgentLogicalKey.enter, .yes, .no, .arrowUp, .arrowDown, .tab, .escape]) { key in
                            Button {
                                Task { await inbox.sendKeys([key], to: sessionID) }
                            } label: {
                                Text(key.label)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(key == .enter || key == .yes ? .white : PocketPalette.ink)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(
                                        key == .enter || key == .yes
                                            ? PocketPalette.accent
                                            : PocketPalette.canvas,
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(PocketPalette.line, lineWidth: key == .enter || key == .yes ? 0 : 1)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(key.accessibilityLabel)
                        }
                    }

                    Button {
                        confirmInterrupt = true
                    } label: {
                        Text("Ctrl+C")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Color.red.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("发送中断信号 Ctrl+C")
                }
            }
        }
        .padding(12)
        .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(session.status == .needsYou ? PocketPalette.amber.opacity(0.35) : PocketPalette.line, lineWidth: 1)
        }
    }

    private func refreshLiveOutput(silent: Bool) async {
        guard !isRefreshingOutput else { return }
        isRefreshingOutput = true
        await inbox.refreshTerminalOutput(for: sessionID, lines: 120, silent: silent)
        isRefreshingOutput = false
    }

    private func sessionContext(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                AgentMark(agent: session.agent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.agent + " · " + session.model)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PocketPalette.ink)
                    Text("\(session.repository)  /  \(session.branch)")
                        .font(.caption.monospaced())
                        .foregroundStyle(PocketPalette.muted)
                }
                Spacer()
                StatusBadge(status: session.status, rawWord: session.rawStatusWord)
            }

            HStack(spacing: 6) {
                Image(systemName: "desktopcomputer")
                Text(session.computer)
                Text("·")
                Image(systemName: "lock.shield")
                Text(inbox.connectionName)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(PocketPalette.muted)
        }
        .padding(15)
        .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(PocketPalette.line).frame(height: 1) }
    }

    private func composer(_ session: AgentSession) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("给智能体发送消息…", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .background(PocketPalette.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .submitLabel(.send)
                    .onSubmit(send)

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.tint(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .gray : PocketPalette.accent), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("发送消息")
            }
            Text(inbox.isLive ? "SSH 直连 \(session.computer) · 通过 \(inbox.activeBackendTitle) 发送" : "预览模式 · 消息只保存在这台设备，不会发送到电脑")
                .font(.caption2)
                .foregroundStyle(PocketPalette.muted)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(PocketPalette.line).frame(height: 1) }
    }

    private func send() {
        let message = draft
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        composerFocused = false
        Task { await inbox.send(message, to: sessionID) }
    }
}

private struct TimelineBubble: View {
    let entry: TimelineEntry
    let agent: String

    var body: some View {
        switch entry.kind {
        case .system:
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                Text(entry.text)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(PocketPalette.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
        case .agent:
            HStack(alignment: .bottom, spacing: 8) {
                AgentMark(agent: agent)
                    .scaleEffect(0.78)
                    .frame(width: 31, height: 34)
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.text)
                        .font(.body)
                        .foregroundStyle(PocketPalette.ink)
                    Text(entry.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
                .padding(13)
                .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                Spacer(minLength: 28)
            }
        case .user:
            HStack(alignment: .bottom) {
                Spacer(minLength: 45)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(entry.text)
                        .font(.body)
                        .foregroundStyle(.white)
                    Text(entry.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(13)
                .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }
}

private struct TerminalSnapshotView: View {
    @EnvironmentObject private var inbox: InboxStore
    let sessionID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = false
    @State private var confirmInterrupt = false

    private var session: AgentSession? {
        inbox.session(id: sessionID)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView([.horizontal, .vertical]) {
                    Text(session?.terminalText ?? "")
                        .font(.system(size: 13, weight: .regular, design: .monospaced))
                        .foregroundStyle(Color(red: 0.85, green: 0.90, blue: 0.86))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                }
                .background(Color(red: 0.08, green: 0.10, blue: 0.11))

                if inbox.isLive && inbox.supportsInteractiveKeys {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([AgentLogicalKey.enter, .yes, .no, .arrowUp, .arrowDown, .tab, .escape]) { key in
                                Button {
                                    Task {
                                        await inbox.sendKeys([key], to: sessionID)
                                        await refresh()
                                    }
                                } label: {
                                    Text(key.label)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .foregroundStyle(.white)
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
                    .background(Color(red: 0.11, green: 0.13, blue: 0.15))
                }
            }
            .navigationTitle(session?.terminalAddress.map { "终端 \($0)" } ?? "终端预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if inbox.isLive {
                    ToolbarItemGroup(placement: .topBarLeading) {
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
