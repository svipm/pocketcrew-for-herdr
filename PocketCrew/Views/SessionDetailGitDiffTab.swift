import SwiftUI
import UIKit

@MainActor
extension SessionDetailView {
    // MARK: - Tab 3: Git Diff

    func gitDiffTabView(_ session: AgentSession) -> some View {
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

}
