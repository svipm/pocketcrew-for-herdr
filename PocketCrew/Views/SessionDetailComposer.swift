import SwiftUI
import UIKit

@MainActor
extension SessionDetailView {
    // MARK: - Composer

    func composer(_ session: AgentSession) -> some View {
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

    func copyTerminalOutput(_ rawText: String) {
        let plain = ANSITerminalParser.stripANSI(rawText)
        UIPasteboard.general.string = plain
        inbox.showToast("已复制终端输出", style: .success)
    }

    func refreshLiveOutput(silent: Bool) async {
        guard !isRefreshingOutput else { return }
        isRefreshingOutput = true
        await inbox.refreshTerminalOutput(for: sessionID, lines: 160, silent: silent)
        isRefreshingOutput = false
    }

    func loadGitStatus(force: Bool) async {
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
