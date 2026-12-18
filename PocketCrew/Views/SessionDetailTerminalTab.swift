import SwiftUI
import UIKit

@MainActor
extension SessionDetailView {
    // MARK: - Tab 1: Live Terminal

    func terminalTabView(_ session: AgentSession) -> some View {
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

}
