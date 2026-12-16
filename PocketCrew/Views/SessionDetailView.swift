import SwiftUI

struct SessionDetailView: View {
    @EnvironmentObject private var inbox: InboxStore
    let sessionID: UUID

    @State private var draft = ""
    @State private var showingTerminal = false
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
                    Text(inbox.session(id: sessionID)?.computer ?? "")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await inbox.openRemoteScreen() }
                } label: {
                    Image(systemName: "display")
                        .font(.system(size: 15, weight: .semibold))
                }
                .accessibilityLabel("打开远程电脑屏幕")

                Button { showingTerminal = true } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 15, weight: .semibold))
                }
                .accessibilityLabel("查看终端输出")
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
                    LazyVStack(spacing: 16) {
                        ForEach(session.timeline) { entry in
                            TimelineBubble(entry: entry, agent: session.agent)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 18)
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
            Text(inbox.isLive ? "SSH 直连 \(session.computer) · 通过 Herdr Core 发送" : "预览模式 · 消息只保存在这台设备，不会发送到电脑")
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
            ScrollView([.horizontal, .vertical]) {
                Text(session?.terminalText ?? "")
                    .font(.system(size: 13, weight: .regular, design: .monospaced))
                    .foregroundStyle(Color(red: 0.85, green: 0.90, blue: 0.86))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
            .background(Color(red: 0.08, green: 0.10, blue: 0.11))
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
