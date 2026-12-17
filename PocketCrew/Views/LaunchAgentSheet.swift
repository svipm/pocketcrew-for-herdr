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
    @State private var cwdEditedManually = false
    @State private var initialPrompt = ""
    @State private var showingDirectoryPicker = false
    @State private var launchError: String?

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
                    .foregroundStyle(PocketPalette.ink)
                    .onChange(of: selectedKind) { _, newKind in
                        if !nameEditedManually {
                            name = LaunchAgentRequest.defaultName(for: newKind)
                        }
                    }

                    TextField("Agent 名称（如 codex-fix）", text: $name)
                        .font(.callout.monospaced())
                        .foregroundStyle(PocketPalette.ink)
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
                .listRowBackground(PocketPalette.card)

                Section("目标位置") {
                    Picker("工作区", selection: $selectedWorkspaceID) {
                        Text("新建工作区").tag("")
                        ForEach(inbox.workspaces) { ws in
                            Text("\(ws.displayLabel) (\(ws.workspaceID))").tag(ws.workspaceID)
                        }
                    }
                    .foregroundStyle(PocketPalette.ink)
                    .onChange(of: selectedWorkspaceID) { _, newWS in
                        if !cwdEditedManually,
                           let ws = inbox.workspaces.first(where: { $0.workspaceID == newWS }),
                           let wsCwd = ws.cwd, !wsCwd.isEmpty {
                            cwd = wsCwd
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("工作目录（可选，如 ~/Projects）", text: $cwd)
                            .font(.callout.monospaced())
                            .foregroundStyle(PocketPalette.ink)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: cwd) { _, newValue in
                                let wsCwd = inbox.workspaces.first(where: { $0.workspaceID == selectedWorkspaceID })?.cwd
                                if newValue != wsCwd {
                                    cwdEditedManually = !newValue.isEmpty
                                }
                            }

                        if inbox.supportsHostCompanion {
                            Button {
                                PocketHaptics.selection()
                                showingDirectoryPicker = true
                            } label: {
                                Label("浏览电脑目录", systemImage: "folder")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PocketPalette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(PocketPalette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .layoutPriority(1)
                            .disabled(inbox.isLaunchingAgent)
                        }
                    }

                    Text("将在选定工作区中新建标签页启动；若选择「新建工作区」，将在电脑 Herdr 中创建独立工作区。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
                .listRowBackground(PocketPalette.card)

                Section("首个任务提示词（可选）") {
                    TextField("例如：检查最新改动并运行单元测试", text: $initialPrompt, axis: .vertical)
                        .foregroundStyle(PocketPalette.ink)
                        .lineLimit(2...6)
                    Text("若填写，会在 Agent 启动就绪后自动发送。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
                .listRowBackground(PocketPalette.card)

                if let launchError {
                    Section {
                        Label(launchError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(PocketPalette.danger)
                    }
                    .listRowBackground(PocketPalette.card)
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if inbox.isLaunchingAgent {
                                ProgressView()
                                    .tint(PocketPalette.accent)
                                    .padding(.trailing, 8)
                                Text("正在电脑上启动 \(selectedKind.displayName)…")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(PocketPalette.accent)
                            } else {
                                Label("在电脑上启动 Agent", systemImage: "play.fill")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(canSubmit ? PocketPalette.accent : PocketPalette.muted)
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                }
                .listRowBackground(PocketPalette.card)
            }
            .scrollContentBackground(.hidden)
            .background(PocketPalette.canvas)
            .tint(PocketPalette.accent)
            .navigationTitle("新建 Herdr Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(inbox.isLaunchingAgent)
                }
            }
            .sheet(isPresented: $showingDirectoryPicker) {
                HostDirectoryPickerSheet(
                    initialPath: trimmedCwd
                ) { chosenPath in
                    cwd = chosenPath
                    cwdEditedManually = true
                }
                .environmentObject(inbox)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onAppear {
                if selectedWorkspaceID.isEmpty,
                   let focused = inbox.workspaces.first(where: { $0.focused == true }) ?? inbox.workspaces.first {
                    selectedWorkspaceID = focused.workspaceID
                    if cwd.isEmpty, let wsCwd = focused.cwd, !wsCwd.isEmpty {
                        cwd = wsCwd
                    }
                }
            }
        }
    }

    private var trimmedCwd: String? {
        let value = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func submit() {
        guard canSubmit else { return }
        let trimmedPrompt = initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = LaunchAgentRequest(
            name: trimmedName,
            kind: selectedKind,
            workspaceID: selectedWorkspaceID.isEmpty ? nil : selectedWorkspaceID,
            cwd: trimmedCwd,
            initialPrompt: trimmedPrompt.isEmpty ? nil : trimmedPrompt
        )
        launchError = nil
        Task {
            let outcome = await inbox.launchAgent(request)
            switch outcome {
            case .launched(let launchedSessionID):
                dismiss()
                if launchedSessionID != nil {
                    onLaunched(launchedSessionID)
                }
            case .failed(let message):
                launchError = message
            }
        }
    }
}
