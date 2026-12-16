import SwiftUI

/// Presents a native sheet for launching a new coding agent inside a Herdr tab or workspace.
struct LaunchAgentSheet: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss

    let onLaunched: (UUID?) -> Void

    @State private var selectedKind: HerdrAgentKind = .codex
    @State private var name = LaunchAgentRequest.defaultName(for: .codex)
    @State private var nameEditedManually = false
    @State private var selectedWorkspaceID: String = ""
    @State private var cwd = ""
    @State private var initialPrompt = ""

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isValidName: Bool {
        LaunchAgentRequest.isValidAgentName(trimmedName)
    }

    private var canSubmit: Bool {
        !inbox.isLaunchingAgent && isValidName
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("选择 Agent 类型") {
                    Picker("Agent", selection: $selectedKind) {
                        ForEach(HerdrAgentKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .onChange(of: selectedKind) { _, newKind in
                        if !nameEditedManually {
                            name = LaunchAgentRequest.defaultName(for: newKind)
                        }
                    }

                    TextField("Agent 名称（如 codex-fix）", text: $name)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: name) { _, newValue in
                            if !newValue.hasPrefix(selectedKind.rawValue + "-") {
                                nameEditedManually = true
                            }
                        }

                    if !isValidName {
                        Text("需以小写字母开头，仅含小写字母、数字、下划线或连字符（最长 32 位）。")
                            .font(.caption2)
                            .foregroundStyle(PocketPalette.amber)
                    }
                }

                Section("目标位置") {
                    Picker("工作区", selection: $selectedWorkspaceID) {
                        Text("新建工作区").tag("")
                        ForEach(inbox.workspaces) { ws in
                            Text("\(ws.displayLabel) (\(ws.workspaceID))").tag(ws.workspaceID)
                        }
                    }

                    TextField("工作目录（可选，例如 ~/Documents/GitHub/pocket）", text: $cwd)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Text("将在选定工作区中新建标签页启动；若选择「新建工作区」，将在电脑 Herdr 中创建独立工作区。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }

                Section("首个任务提示词（可选）") {
                    TextField("例如：检查最新改动并运行单元测试", text: $initialPrompt, axis: .vertical)
                        .lineLimit(2...6)
                    Text("若填写，会在 Agent 启动就绪后自动发送。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if inbox.isLaunchingAgent {
                                ProgressView()
                                    .padding(.trailing, 8)
                                Text("正在电脑上启动 \(selectedKind.displayName)…")
                                    .fontWeight(.semibold)
                            } else {
                                Label("在电脑上启动 Agent", systemImage: "play.fill")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .navigationTitle("新建 Herdr Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(inbox.isLaunchingAgent)
                }
            }
            .onAppear {
                if selectedWorkspaceID.isEmpty, let focused = inbox.workspaces.first(where: { $0.focused == true }) ?? inbox.workspaces.first {
                    selectedWorkspaceID = focused.workspaceID
                }
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        let request = LaunchAgentRequest(
            name: trimmedName,
            kind: selectedKind,
            workspaceID: selectedWorkspaceID.isEmpty ? nil : selectedWorkspaceID,
            cwd: cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : cwd.trimmingCharacters(in: .whitespacesAndNewlines),
            initialPrompt: initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        Task {
            let launchedSessionID = await inbox.launchAgent(request)
            dismiss()
            if launchedSessionID != nil {
                onLaunched(launchedSessionID)
            }
        }
    }
}
