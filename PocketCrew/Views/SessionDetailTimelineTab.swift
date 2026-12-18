import SwiftUI
import UIKit

@MainActor
extension SessionDetailView {
    // MARK: - Tab 2: Conversation Timeline

    func timelineTabView(_ session: AgentSession) -> some View {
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

}
