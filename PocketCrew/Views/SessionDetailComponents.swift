import SwiftUI
import UIKit

// MARK: - ANSI Terminal Text View

struct ANSITerminalTextView: View, Equatable {
    let rawText: String
    let fontSize: Double
    var wrapLines: Bool = true

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rawText == rhs.rawText && lhs.fontSize == rhs.fontSize && lhs.wrapLines == rhs.wrapLines
    }

    var body: some View {
        let normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayText = trimmed.isEmpty ? "正在读取终端输出…" : normalized

        Text(ANSITerminalParser.parse(displayText, fontSize: CGFloat(fontSize)))
            .textSelection(.enabled)
            .fixedSize(horizontal: !wrapLines, vertical: true)
            .frame(maxWidth: wrapLines ? .infinity : nil, alignment: .leading)
    }
}

// MARK: - Unified Diff Renderer

struct UnifiedDiffView: View, Equatable {
    let diff: String
    let fontSize: Double

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.diff == rhs.diff && lhs.fontSize == rhs.fontSize
    }

    private static let addedForeground = Color(red: 0.42, green: 0.91, blue: 0.68)
    private static let removedForeground = Color(red: 1.00, green: 0.48, blue: 0.48)
    private static let hunkForeground = Color(red: 0.46, green: 0.90, blue: 0.94)
    private static let headerForeground = Color(red: 0.78, green: 0.84, blue: 0.90)

    var body: some View {
        let lines = diff.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(1200)

        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, rawLine in
                    let line = String(rawLine)
                    let style = lineStyle(for: line)

                    Text(line.isEmpty ? " " : line)
                        .font(.system(size: CGFloat(fontSize), weight: style.isBold ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(style.foreground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 1.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(style.background)
                }
            }
            .padding(.vertical, 8)
            .textSelection(.enabled)
        }
    }

    private struct DiffLineStyle {
        let foreground: Color
        let background: Color
        let isBold: Bool
    }

    private func lineStyle(for line: String) -> DiffLineStyle {
        if line.hasPrefix("@@") {
            return DiffLineStyle(
                foreground: Self.hunkForeground,
                background: Self.hunkForeground.opacity(0.10),
                isBold: true
            )
        }
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff --git") || line.hasPrefix("index ") {
            return DiffLineStyle(
                foreground: Self.headerForeground,
                background: .white.opacity(0.05),
                isBold: true
            )
        }
        if line.hasPrefix("+") {
            return DiffLineStyle(
                foreground: Self.addedForeground,
                background: Self.addedForeground.opacity(0.11),
                isBold: false
            )
        }
        if line.hasPrefix("-") {
            return DiffLineStyle(
                foreground: Self.removedForeground,
                background: Self.removedForeground.opacity(0.11),
                isBold: false
            )
        }
        return DiffLineStyle(
            foreground: PocketPalette.terminalForeground.opacity(0.88),
            background: .clear,
            isBold: false
        )
    }
}

// MARK: - Timeline Bubble

struct TimelineBubble: View {
    let entry: TimelineEntry
    let agent: String
    let onCopy: (String) -> Void

    var body: some View {
        switch entry.kind {
        case .system:
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                Text(entry.text)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(PocketPalette.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(PocketPalette.surface.opacity(0.8), in: Capsule())
            .frame(maxWidth: .infinity)
            .contextMenu {
                Button {
                    onCopy(entry.text)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
            }

        case .agent:
            HStack(alignment: .bottom, spacing: 8) {
                AgentMark(agent: agent)
                    .scaleEffect(0.76)
                    .frame(width: 31, height: 34)

                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.text)
                        .font(.body)
                        .foregroundStyle(PocketPalette.ink)
                        .textSelection(.enabled)

                    Text(entry.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
                .padding(13)
                .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(PocketPalette.line, lineWidth: 1)
                }
                .contextMenu {
                    Button {
                        onCopy(entry.text)
                    } label: {
                        Label("复制消息", systemImage: "doc.on.doc")
                    }
                }

                Spacer(minLength: 28)
            }

        case .user:
            HStack(alignment: .bottom) {
                Spacer(minLength: 45)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(entry.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)

                    Text(entry.date, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.78))
                }
                .padding(13)
                .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .contextMenu {
                    Button {
                        onCopy(entry.text)
                    } label: {
                        Label("复制消息", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }
}

// MARK: - Fullscreen Terminal Sheet

struct TerminalSnapshotView: View {
    @EnvironmentObject private var inbox: InboxStore
    @EnvironmentObject private var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    let sessionID: UUID

    @State private var isLoading = false
    @State private var confirmInterrupt = false

    private let bottomAnchorID = "fullscreen-terminal-bottom-anchor"

    private var session: AgentSession? {
        inbox.session(id: sessionID)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 0) {
                            ANSITerminalTextView(
                                rawText: session?.terminalText ?? "",
                                fontSize: settings.terminalFontSize
                            )
                            .equatable()
                            .padding(16)

                            Color.clear
                                .frame(height: 1)
                                .id(bottomAnchorID)
                        }
                    }
                    .background(PocketPalette.terminalBackground)
                    .onAppear {
                        proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                    }
                    .onChange(of: session?.terminalText) { _, _ in
                        proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                    }
                }

                if inbox.isLive && inbox.supportsInteractiveKeys {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([AgentLogicalKey.enter, .yes, .no, .arrowUp, .arrowDown, .tab, .escape]) { key in
                                Button {
                                    PocketHaptics.selection()
                                    Task {
                                        await inbox.sendKeys([key], to: sessionID)
                                        await refresh()
                                    }
                                } label: {
                                    Text(key.label)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .foregroundStyle(PocketPalette.terminalForeground)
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
                    .background(PocketPalette.terminalBackground.opacity(0.95))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(.white.opacity(0.10))
                            .frame(height: 1)
                    }
                }
            }
            .navigationTitle(session?.terminalAddress.map { "终端 \($0)" } ?? "终端预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if inbox.isLive {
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

                    Button {
                        let plain = ANSITerminalParser.stripANSI(session?.terminalText ?? "")
                        UIPasteboard.general.string = plain
                        inbox.showToast("已复制终端输出", style: .success)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel("复制终端输出")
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
