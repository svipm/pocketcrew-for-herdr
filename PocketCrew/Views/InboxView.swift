import SwiftUI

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

private enum InboxLayout: String, CaseIterable, Identifiable {
    case cards = "卡片"
    case compact = "列表"
    var id: String { rawValue }
}

struct InboxView: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter: InboxFilter = .all
    @State private var layout: InboxLayout = .cards
    @State private var query = ""

    private var visibleSessions: [AgentSession] {
        inbox.sessions
            .filter { filter.includes($0.status) }
            .filter { session in
                query.isEmpty || [session.title, session.repository, session.agent, session.computer]
                    .contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .sorted { lhs, rhs in
                if lhs.status == .needsYou && rhs.status != .needsYou { return true }
                if rhs.status == .needsYou && lhs.status != .needsYou { return false }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    private var waitingCount: Int { inbox.sessions.filter { $0.status == .needsYou }.count }
    private var runningCount: Int { inbox.sessions.filter { $0.status == .running }.count }

    private func layoutSymbol(for option: InboxLayout) -> String {
        option == .cards ? "square.grid.2x2.fill" : "list.bullet"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    hero
                    attentionCard
                    filterBar
                    sessionList
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 105)
            }
            .background {
                ZStack(alignment: .top) {
                    PocketPalette.canvas.ignoresSafeArea()
                    LinearGradient(
                        colors: [PocketPalette.accent.opacity(0.13), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 340)
                    .ignoresSafeArea(edges: .top)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomDock
            }
            .toolbar(.hidden, for: .navigationBar)
            .searchable(text: $query, prompt: "搜索智能体、项目或电脑")
            .alert("操作提示", isPresented: noticeIsPresented) {
                Button("知道了", role: .cancel) { inbox.dismissNotice() }
            } message: {
                Text(inbox.notice ?? "")
            }
            .navigationDestination(for: UUID.self) { sessionID in
                SessionDetailView(sessionID: sessionID)
                    .navigationTransition(.zoom(sourceID: sessionID, in: layoutNamespace))
            }
        }
        .tint(PocketPalette.accent)
        .preferredColorScheme(.light)
    }

    private var noticeIsPresented: Binding<Bool> {
        Binding(get: { inbox.notice != nil }, set: { if !$0 { inbox.dismissNotice() } })
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(alignment: .center) {
                HStack(spacing: 11) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 45, height: 45)
                        .background {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(LinearGradient(colors: [PocketPalette.accent, PocketPalette.accent.opacity(0.70)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        .shadow(color: PocketPalette.accent.opacity(0.24), radius: 14, y: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PocketCrew")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(PocketPalette.ink)
                        Text("智能体工作台")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(PocketPalette.muted)
                    }
                }
                Spacer()
                NavigationLink {
                    ConnectionSetupView()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 43, height: 43)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
                .tint(PocketPalette.accent)
                .accessibilityLabel("添加电脑")
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(Date.now.formatted(.dateTime.month(.wide).day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.accent)
                Text("你的开发进度，一目了然。")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .tracking(-0.8)
                    .foregroundStyle(PocketPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("随时查看 Codex 与 Claude Code 会话")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }
        }
        .padding(.top, 6)
    }

    private var attentionCard: some View {
        HStack(spacing: 0) {
            attentionMetric(
                value: waitingCount,
                title: "等待回复",
                subtitle: waitingCount == 0 ? "目前没有待处理" : "有任务需要你决定",
                symbol: "hand.raised.fill",
                tint: PocketPalette.amber
            )
            Rectangle()
                .fill(PocketPalette.line.opacity(0.7))
                .frame(width: 1, height: 52)
                .padding(.horizontal, 17)
            attentionMetric(
                value: runningCount,
                title: "正在运行",
                subtitle: "智能体正在处理任务",
                symbol: "sparkles",
                tint: PocketPalette.accent
            )
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
        .background(.white.opacity(0.91), in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .strokeBorder(.white.opacity(0.95), lineWidth: 1)
        }
        .shadow(color: PocketPalette.ink.opacity(0.055), radius: 20, y: 8)
        .accessibilityElement(children: .combine)
    }

    private func attentionMetric(value: Int, title: String, subtitle: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 31, height: 31)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(PocketPalette.muted)
                Text(value, format: .number)
                    .font(.system(size: 29, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(PocketPalette.ink)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PocketPalette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("会话")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(PocketPalette.ink)
                    Text("\(visibleSessions.count) 个工作区")
                        .font(.caption)
                        .foregroundStyle(PocketPalette.muted)
                }
                Spacer()
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(InboxLayout.allCases) { option in
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { layout = option }
                            } label: {
                                Image(systemName: layoutSymbol(for: option))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(layout == option ? PocketPalette.accent : PocketPalette.muted)
                                    .frame(width: 37, height: 35)
                                    .contentTransition(.symbolEffect(.replace))
                                    .glassEffect(layout == option ? .regular.tint(.white) : .clear, in: .rect(cornerRadius: 11))
                                    .glassEffectID(option.id, in: layoutNamespace)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.rawValue + "视图")
                            .accessibilityAddTraits(layout == option ? .isSelected : [])
                        }
                    }
                }
            }

            GlassEffectContainer(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(InboxFilter.allCases) { option in
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.27)) { filter = option }
                            } label: {
                                HStack(spacing: 6) {
                                    if filter == option {
                                        Image(systemName: option == .all ? "line.3.horizontal.decrease" : option == .needsYou ? "hand.raised.fill" : option == .running ? "sparkles" : "checkmark.circle.fill")
                                            .font(.system(size: 11, weight: .bold))
                                            .contentTransition(.symbolEffect(.replace))
                                    }
                                    Text(option.rawValue)
                                        .font(.subheadline.weight(.semibold))
                                        .fixedSize()
                                }
                                .foregroundStyle(filter == option ? PocketPalette.accent : PocketPalette.muted)
                                .padding(.horizontal, 14)
                                .frame(height: 39)
                                .glassEffect(filter == option ? .regular.tint(.white) : .clear, in: .capsule)
                                .glassEffectID(option.id, in: layoutNamespace)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(filter == option ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    @Namespace private var layoutNamespace

    private var sessionList: some View {
        LazyVStack(spacing: layout == .cards ? 14 : 9) {
            if visibleSessions.isEmpty {
                ContentUnavailableView("这里还没有会话", systemImage: "tray", description: Text("试试其他筛选条件或搜索词。"))
                    .padding(.top, 22)
            } else {
                ForEach(visibleSessions) { session in
                    NavigationLink(value: session.id) {
                        SessionCard(session: session, compact: layout == .compact)
                    }
                    .buttonStyle(.plain)
                    .matchedTransitionSource(id: session.id, in: layoutNamespace)
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: filter)
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: layout)
    }

    private var bottomDock: some View {
        HStack(spacing: 11) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PocketPalette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("预览模式")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PocketPalette.ink)
                Text("演示数据仅保存在本机，尚未连接电脑")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PocketPalette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            Image(systemName: "info.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(PocketPalette.accent.opacity(0.75))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background {
            Capsule()
                .fill(.regularMaterial)
                .overlay(Capsule().strokeBorder(.white.opacity(0.85), lineWidth: 1))
        }
        .shadow(color: PocketPalette.ink.opacity(0.08), radius: 18, y: 7)
        .padding(.horizontal, 18)
        .padding(.top, 7)
        .padding(.bottom, 7)
        .background {
            LinearGradient(colors: [.clear, PocketPalette.canvas.opacity(0.88)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

private struct SessionCard: View {
    let session: AgentSession
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            HStack(alignment: .top, spacing: 12) {
                AgentMark(agent: session.agent)
                VStack(alignment: .leading, spacing: 5) {
                    Text(session.title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(1)
                    Label(session.agent, systemImage: "sparkles")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PocketPalette.muted)
                        .labelStyle(.titleAndIcon)
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 8) {
                    StatusBadge(status: session.status)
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
                    .lineSpacing(3)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 7) {
                Label(session.repository, systemImage: "folder")
                Text("·")
                Label(session.branch, systemImage: "arrow.branch")
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "desktopcomputer")
                    .foregroundStyle(PocketPalette.muted)
                Text(session.computer)
                    .lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(PocketPalette.muted)
        }
        .padding(compact ? 13 : 16)
        .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(session.status == .needsYou ? PocketPalette.amber.opacity(0.20) : .white, lineWidth: 1)
        }
        .shadow(color: PocketPalette.ink.opacity(0.045), radius: 15, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct AgentMark: View {
    let agent: String
    private var isClaude: Bool { agent.localizedCaseInsensitiveContains("claude") }
    private var symbol: String { isClaude ? "sparkle" : "chevron.left.forwardslash.chevron.right" }
    private var color: Color { isClaude ? PocketPalette.violet : PocketPalette.accent }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 43, height: 43)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct StatusBadge: View {
    let status: AgentStatus

    var body: some View {
        Label(status.localizedTitle, systemImage: status.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(status.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(status.color.opacity(0.10), in: .capsule)
            .accessibilityLabel("状态：\(status.localizedTitle)")
    }
}

extension AgentStatus {
    var localizedTitle: String {
        switch self {
        case .needsYou: "待你处理"
        case .running: "运行中"
        case .completed: "已完成"
        case .idle: "已暂停"
        }
    }
}
