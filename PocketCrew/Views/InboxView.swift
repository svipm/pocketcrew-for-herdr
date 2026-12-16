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

private enum InboxLayout: String, CaseIterable, Identifiable {
    case cards = "卡片"
    case compact = "列表"
    var id: String { rawValue }
}

struct InboxView: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter: InboxFilter = .all
    @State private var selectedWorkspaceID: String? = nil
    @State private var layout: InboxLayout = .cards
    @State private var query = ""
    @State private var showingConnectionSetup = false
    @State private var showingLaunchAgent = false
    @State private var showingQRScanner = false
    @State private var navigationPath: [UUID] = []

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

    private var waitingCount: Int { inbox.sessions.filter { $0.status == .needsYou }.count }
    private var runningCount: Int { inbox.sessions.filter { $0.status == .running }.count }

    private func layoutSymbol(for option: InboxLayout) -> String {
        option == .cards ? "square.grid.2x2.fill" : "list.bullet"
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    attentionCard
                    searchField
                    filterBar
                    sessionList
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 108)
            }
            .refreshable {
                await inbox.refreshSessions(silent: false)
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
            .alert("操作提示", isPresented: noticeIsPresented) {
                Button("知道了", role: .cancel) { inbox.dismissNotice() }
            } message: {
                Text(inbox.notice ?? "")
            }
            .sheet(item: $inbox.pendingHostKeyApproval) { approval in
                HostKeyApprovalSheet(
                    approval: approval,
                    onApprove: { Task { await inbox.approveHostKeyAndConnect(approval) } },
                    onCancel: { inbox.rejectHostKeyApproval() }
                )
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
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
            .fullScreenCover(item: $inbox.activeRemoteScreen) { screen in
                RemoteDesktopView(session: screen) {
                    Task { await inbox.closeRemoteScreen() }
                }
            }
            .navigationDestination(for: UUID.self) { sessionID in
                SessionDetailView(sessionID: sessionID)
                    .navigationTransition(.zoom(sourceID: sessionID, in: layoutNamespace))
            }
            .navigationDestination(isPresented: $showingConnectionSetup) {
                ConnectionSetupView()
            }
            .task {
                await inbox.loadSavedProfiles(autoConnectIfPossible: true)
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                if inbox.isLive {
                    await inbox.refreshSessions(silent: true)
                }
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .seconds(10))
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
        .onChange(of: inbox.workspaces) { _, latest in
            if let selectedWorkspaceID, !latest.contains(where: { $0.workspaceID == selectedWorkspaceID }) {
                self.selectedWorkspaceID = nil
            }
        }
        .tint(PocketPalette.accent)
        .preferredColorScheme(.light)
    }

    private var noticeIsPresented: Binding<Bool> {
        Binding(get: { inbox.notice != nil }, set: { if !$0 { inbox.dismissNotice() } })
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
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
                        Text("智能体与远程电脑工作台")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(PocketPalette.muted)
                    }
                }
                Spacer()

                if inbox.supportsAgentManagement {
                    Button {
                        showingLaunchAgent = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 43, height: 43)
                    }
                    .buttonStyle(.glass)
                    .tint(PocketPalette.accent)
                    .accessibilityLabel("在电脑上新建 Agent")
                }

                Button {
                    showingQRScanner = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 43, height: 43)
                }
                .buttonStyle(.glass)
                .tint(PocketPalette.accent)
                .accessibilityLabel("扫码一键配对电脑")

                Button {
                    showingConnectionSetup = true
                } label: {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 43, height: 43)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
                .tint(PocketPalette.accent)
                .accessibilityLabel("管理电脑连接")
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(Date.now.formatted(.dateTime.month(.wide).day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.accent)
                Text("你的 Agent，随时可接管。")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .tracking(-0.8)
                    .foregroundStyle(PocketPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("连接电脑上的 Herdr · 手机上继续 Agent 对话、处理审批与按需接管屏幕")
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

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(PocketPalette.muted)
            TextField("搜索智能体、项目、终端或电脑", text: $query)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(PocketPalette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PocketPalette.line.opacity(0.75), lineWidth: 1)
        }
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
                if inbox.isLive {
                    Button {
                        Task { await inbox.refreshSessions(silent: false) }
                    } label: {
                        Group {
                            if inbox.isRefreshing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                        }
                        .frame(width: 35, height: 35)
                    }
                    .buttonStyle(.glass)
                    .tint(PocketPalette.accent)
                    .disabled(inbox.isRefreshing)
                    .accessibilityLabel("刷新实时会话")
                }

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

            if inbox.workspaces.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        workspaceChip(id: nil, label: "全部工作区")
                        ForEach(inbox.workspaces) { ws in
                            workspaceChip(id: ws.workspaceID, label: ws.displayLabel)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func workspaceChip(id: String?, label: String) -> some View {
        let isSelected = selectedWorkspaceID == id
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                selectedWorkspaceID = id
            }
        } label: {
            Label(label, systemImage: id == nil ? "square.stack.3d.up" : "folder")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .white : PocketPalette.muted)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(isSelected ? PocketPalette.accent : .white.opacity(0.85), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(isSelected ? .clear : PocketPalette.line, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @Namespace private var layoutNamespace

    private var sessionList: some View {
        LazyVStack(spacing: layout == .cards ? 14 : 9) {
            if !inbox.isLive {
                connectOnboardingCard
            } else if visibleSessions.isEmpty {
                ContentUnavailableView(
                    "电脑上暂无活跃 Agent",
                    systemImage: "tray",
                    description: Text("点击右上角 + 可直接在电脑 Herdr 中启动新 Agent，下拉可刷新，或点下方「屏幕」查看电脑桌面。")
                )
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

    private var connectOnboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(PocketPalette.accent)
                    .frame(width: 42, height: 42)
                    .background(PocketPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("一键配对并连接电脑")
                        .font(.headline)
                        .foregroundStyle(PocketPalette.ink)
                    Text("仅显示电脑 Herdr 的真实会话，无内置模拟数据")
                        .font(.caption)
                        .foregroundStyle(PocketPalette.muted)
                }
            }

            HStack(spacing: 10) {
                Button {
                    showingQRScanner = true
                } label: {
                    Label("扫码一键连接", systemImage: "qrcode.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    pasteAndPairFromClipboard()
                } label: {
                    Label("粘贴配对码", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PocketPalette.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(PocketPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if !inbox.savedProfiles.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("已保存的电脑 · 点一下直接连")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PocketPalette.muted)
                    ForEach(inbox.savedProfiles) { profile in
                        Button {
                            Task { await inbox.connect(to: profile) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "desktopcomputer")
                                    .foregroundStyle(PocketPalette.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PocketPalette.ink)
                                    Text("\(profile.username)@\(profile.hostname):\(profile.port)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(PocketPalette.muted)
                                }
                                Spacer()
                                Text("连接")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PocketPalette.accent)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(PocketPalette.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                showingConnectionSetup = true
            } label: {
                HStack {
                    Text("或手动填写 SSH / 远程屏幕配置")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PocketPalette.muted)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PocketPalette.muted)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PocketPalette.line.opacity(0.8), lineWidth: 1)
        }
        .shadow(color: PocketPalette.ink.opacity(0.05), radius: 16, y: 6)
    }

    private func pasteAndPairFromClipboard() {
        let raw = UIPasteboard.general.string ?? ""
        Task { await inbox.pairAndConnect(from: raw) }
    }

    private var bottomDock: some View {
        HStack(spacing: 11) {
            switch inbox.connectionState {
            case .disconnected:
                HStack(spacing: 10) {
                    Button {
                        showingQRScanner = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(PocketPalette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("尚未连接电脑")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PocketPalette.ink)
                                Text(inbox.savedProfiles.isEmpty ? "点此扫码或粘贴配对码一键连接" : "已保存 \(inbox.savedProfiles.count) 台电脑 · 点此扫码或右侧管理")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(PocketPalette.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        pasteAndPairFromClipboard()
                    } label: {
                        Text("粘贴配对")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(PocketPalette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

            case .connecting(let hostName):
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在连接 \(hostName)…")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PocketPalette.ink)
                    Text("正在进行 SSH 握手与 Herdr 状态同步")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)

            case .connected(let hostName, let serverName, let serverVersion):
                Circle()
                    .fill(inbox.lastRefreshError == nil ? PocketPalette.accent : PocketPalette.amber)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(inbox.isReconnecting ? "正在重连 \(hostName)…" : "已连接 \(hostName)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(1)
                    if let refreshErr = inbox.lastRefreshError {
                        Text("同步异常 · \(refreshErr)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(PocketPalette.amber)
                            .lineLimit(1)
                    } else {
                        Text("\(serverName) \(serverVersion)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(PocketPalette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                if inbox.canOpenRemoteScreen {
                    Button {
                        Task { await inbox.openRemoteScreen() }
                    } label: {
                        Label("屏幕", systemImage: "display")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(PocketPalette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    showingConnectionSetup = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PocketPalette.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("连接设置")

            case .failed(let hostName, _):
                HStack(spacing: 10) {
                    Button {
                        showingConnectionSetup = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(PocketPalette.amber)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("连接 \(hostName) 失败")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PocketPalette.ink)
                                Text("点击检查 SSH 配置或点右侧重试")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(PocketPalette.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                        }
                    }
                    .buttonStyle(.plain)

                    if inbox.activeProfile != nil {
                        Button {
                            Task { await inbox.reconnectActiveHost() }
                        } label: {
                            Text("重试")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(PocketPalette.amber, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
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

private struct HostKeyApprovalSheet: View {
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
                        Text("\(approval.profile.name) · \(approval.profile.hostname):\(approval.profile.port)")
                            .font(.caption.monospaced())
                            .foregroundStyle(PocketPalette.muted)
                    }
                }

                Text("这是首次连接这台电脑。请在电脑上运行 `ssh-keygen -lf` 核对以下 SHA256 指纹一致后再信任：")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.ink)

                Text(approval.fingerprint)
                    .font(.footnote.monospaced().weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PocketPalette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 43, height: 43)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct StatusBadge: View {
    let status: AgentStatus
    var rawWord: String? = nil

    private var displayTitle: String {
        if let rawWord, !rawWord.isEmpty, rawWord.lowercased() != status.rawValue.lowercased() {
            return "\(status.localizedTitle) · \(rawWord)"
        }
        return status.localizedTitle
    }

    var body: some View {
        Label(displayTitle, systemImage: status.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(status.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(status.color.opacity(0.10), in: .capsule)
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
