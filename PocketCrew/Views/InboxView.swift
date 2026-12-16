import SwiftUI

private enum InboxFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case needsYou = "Needs you"
    case running = "Running"
    case completed = "Done"

    var id: String { rawValue }

    func includes(_ status: AgentStatus) -> Bool {
        switch self {
        case .all: return true
        case .needsYou: return status == .needsYou
        case .running: return status == .running
        case .completed: return status == .completed
        }
    }
}

struct InboxView: View {
    @EnvironmentObject private var inbox: InboxStore
    @State private var filter: InboxFilter = .all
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    previewBanner
                    attentionSummary
                    filterPicker
                    sessionList
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 30)
            }
            .background(PocketPalette.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .searchable(text: $query, prompt: "Agents, projects, computers")
            .alert("Preview mode", isPresented: noticeIsPresented) {
                Button("Got it", role: .cancel) { inbox.dismissNotice() }
            } message: {
                Text(inbox.notice ?? "")
            }
            .navigationDestination(for: UUID.self) { sessionID in
                SessionDetailView(sessionID: sessionID)
            }
        }
        .tint(PocketPalette.accent)
    }

    private var noticeIsPresented: Binding<Bool> {
        Binding(
            get: { inbox.notice != nil },
            set: { if !$0 { inbox.dismissNotice() } }
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(PocketPalette.accent)
                    .frame(width: 48, height: 48)
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("PocketCrew")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(PocketPalette.ink)
                Text("Herdr agents, within reach")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }

            Spacer()

            NavigationLink {
                ConnectionSetupView()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PocketPalette.ink)
                    .frame(width: 42, height: 42)
                    .background(.white, in: Circle())
                    .overlay(Circle().stroke(PocketPalette.line, lineWidth: 1))
            }
            .accessibilityLabel("Connect a computer")
        }
    }

    private var previewBanner: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PocketPalette.accent)
                .frame(width: 32, height: 32)
                .background(PocketPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text("Preview data · no computer connected")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                Text("Explore the flow. Prompts stay on this device.")
                    .font(.caption)
                    .foregroundStyle(PocketPalette.muted)
            }
            Spacer(minLength: 2)
        }
        .padding(13)
        .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PocketPalette.line, lineWidth: 1))
    }

    private var attentionSummary: some View {
        let waiting = inbox.sessions.filter { $0.status == .needsYou }.count
        let running = inbox.sessions.filter { $0.status == .running }.count

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Needs a reply", systemImage: "hand.raised.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PocketPalette.amber)
                    Spacer()
                    Text("\(waiting)")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(PocketPalette.ink)
                }
                Text(waiting == 1 ? "One agent is waiting for you" : "\(waiting) agents are waiting for you")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PocketPalette.line, lineWidth: 1))

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Working", systemImage: "circle.dotted")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PocketPalette.accent)
                    Spacer()
                    Text("\(running)")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(PocketPalette.ink)
                }
                Text("Agents still making progress")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PocketPalette.line, lineWidth: 1))
        }
    }

    private var filterPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(InboxFilter.allCases) { option in
                    Button { filter = option } label: {
                        Text(option.rawValue)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(filter == option ? .white : PocketPalette.muted)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 10)
                            .background(filter == option ? PocketPalette.ink : .white, in: Capsule())
                            .overlay(Capsule().stroke(filter == option ? .clear : PocketPalette.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var sessionList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("SESSIONS")
                    .font(.caption.weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(PocketPalette.muted)
                Spacer()
                Text("\(visibleSessions.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.muted)
            }

            if visibleSessions.isEmpty {
                ContentUnavailableView("No sessions here", systemImage: "tray", description: Text("Try another filter or search term."))
                    .padding(.top, 14)
            } else {
                ForEach(visibleSessions) { session in
                    NavigationLink(value: session.id) {
                        SessionCard(session: session)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct SessionCard: View {
    let session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 11) {
                AgentMark(agent: session.agent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(PocketPalette.ink)
                    Text("\(session.repository)  ·  \(session.branch)")
                        .font(.caption.monospaced())
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(session.updatedAt, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.muted)
            }

            Text(session.summary)
                .font(.subheadline)
                .foregroundStyle(PocketPalette.ink.opacity(0.85))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                StatusBadge(status: session.status)
                Spacer()
                Label(session.computer, systemImage: "desktopcomputer")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(PocketPalette.muted)
            }
        }
        .padding(15)
        .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PocketPalette.line, lineWidth: 1))
    }
}

struct AgentMark: View {
    let agent: String

    private var symbol: String { agent.localizedCaseInsensitiveContains("claude") ? "sparkle" : "chevron.left.forwardslash.chevron.right" }
    private var color: Color { agent.localizedCaseInsensitiveContains("claude") ? PocketPalette.violet : PocketPalette.accent }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 38, height: 38)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct StatusBadge: View {
    let status: AgentStatus

    var body: some View {
        Label(status.rawValue, systemImage: status.symbol)
            .font(.caption2.weight(.bold))
            .foregroundStyle(status.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(status.color.opacity(0.10), in: Capsule())
    }
}
