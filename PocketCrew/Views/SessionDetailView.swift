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
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingTerminal = true } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 16, weight: .semibold))
                }
                .accessibilityLabel("查看终端输出")
            }
        }
        .sheet(isPresented: $showingTerminal) {
            if let session = inbox.session(id: sessionID) {
                TerminalSnapshotView(session: session)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .background(PocketPalette.canvas.ignoresSafeArea())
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

            composer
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
                StatusBadge(status: session.status)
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

    private var composer: some View {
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
            Text("预览模式 · 消息只保存在这台设备，不会发送到电脑")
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
    let session: AgentSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Text(session.terminalText)
                    .font(.system(size: 13, weight: .regular, design: .monospaced))
                    .foregroundStyle(Color(red: 0.85, green: 0.90, blue: 0.86))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
            .background(Color(red: 0.08, green: 0.10, blue: 0.11))
            .navigationTitle("终端预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
