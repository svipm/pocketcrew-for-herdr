import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettingsStore
    @EnvironmentObject private var inbox: InboxStore

    @State private var newQuickPrompt = ""
    @State private var showingNotificationSettings = false

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "4"
        return "v\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("外观与显示") {
                    Picker("主题模式", selection: $settings.appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Label(option.title, systemImage: option.symbol).tag(option)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("终端字号")
                            Spacer()
                            Text("\(Int(settings.terminalFontSize.rounded())) pt")
                                .font(.caption.monospaced())
                                .foregroundStyle(PocketPalette.muted)
                        }
                        Slider(value: $settings.terminalFontSize, in: 10...18, step: 0.5)
                            .tint(PocketPalette.accent)

                        Text(
                            ANSITerminalParser.parse(
                                "\u{1B}[32m✓\u{1B}[0m \u{1B}[1mherdr\u{1B}[0m \u{1B}[36mcodex-main\u{1B}[0m · 实时终端颜色预览",
                                defaultForeground: PocketPalette.terminalForeground,
                                fontSize: CGFloat(settings.terminalFontSize)
                            )
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(PocketPalette.terminalBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(.vertical, 4)

                    Toggle("触觉反馈（Haptics）", isOn: $settings.hapticsEnabled)
                        .tint(PocketPalette.accent)
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { settings.appLockEnabled },
                        set: { enable in
                            if enable {
                                Task {
                                    let ok = await settings.authenticate(
                                        reason: "开启 \(settings.biometryDisplayName) 锁定保护 SSH 凭据",
                                        forcePrompt: true
                                    )
                                    if ok {
                                        settings.appLockEnabled = true
                                        inbox.showToast("已开启 \(settings.biometryDisplayName) 安全锁", style: .success)
                                    }
                                }
                            } else {
                                settings.appLockEnabled = false
                                inbox.showToast("已关闭应用锁", style: .info)
                            }
                        }
                    )) {
                        Label("\(settings.biometryDisplayName) 应用锁", systemImage: "faceid")
                    }
                    .tint(PocketPalette.accent)
                } header: {
                    Text("安全与隐私")
                } footer: {
                    Text("SSH 密码、私钥、伴侣令牌与 VNC 密码均加密保存在本机 iOS 钥匙串（WhenUnlockedThisDeviceOnly），不会上传至任何第三方服务器。")
                }

                Section {
                    ForEach(Array(settings.quickPrompts.enumerated()), id: \.offset) { idx, prompt in
                        Text(prompt)
                            .font(.subheadline)
                            .swipeActions {
                                Button(role: .destructive) {
                                    settings.removeQuickPrompt(at: IndexSet(integer: idx))
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }

                    HStack(spacing: 8) {
                        TextField("添加快捷指令，如：只改测试不改业务", text: $newQuickPrompt)
                        Button("添加") {
                            let trimmed = newQuickPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            settings.addQuickPrompt(trimmed)
                            newQuickPrompt = ""
                            PocketHaptics.impact(.light)
                        }
                        .disabled(newQuickPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button("恢复默认快捷指令") {
                        settings.resetQuickPrompts()
                        inbox.showToast("已恢复默认快捷指令", style: .info)
                    }
                    .font(.caption)
                    .foregroundStyle(PocketPalette.muted)
                } header: {
                    Text("会话快捷指令")
                } footer: {
                    Text("快捷指令会显示在会话输入框上方，一键发送常用提示词。")
                }

                Section("电脑端后台伴侣安装命令") {
                    copyableCommandRow(
                        label: "macOS 一键安装并出码",
                        command: "bash scripts/setup-host-macos.sh"
                    )
                    copyableCommandRow(
                        label: "Windows PowerShell 一键安装并出码",
                        command: "powershell -ExecutionPolicy Bypass -File scripts\\setup-host-windows.ps1"
                    )
                    copyableCommandRow(
                        label: "随时重新打印配对二维码",
                        command: "node host/bin/pocketcrew-host.mjs pair"
                    )
                }

                Section("Agent 通知提醒") {
                    Button {
                        showingNotificationSettings = true
                    } label: {
                        Label("配置通知渠道", systemImage: "bell.badge")
                    }
                    if !inbox.isLive || !inbox.supportsHostCompanion {
                        Text("连接启用 Host Companion 的电脑后即可配置。")
                            .font(.caption)
                            .foregroundStyle(PocketPalette.muted)
                    }
                }

                Section("关于 PocketCrew") {
                    LabeledContent("版本", value: appVersionText)
                    LabeledContent("通信架构", value: "LAN / Tailscale SSH 直连")
                    LabeledContent("伴侣协议", value: "PocketCrew Host v0.3 (HTTP + WS)")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showingNotificationSettings) {
                HostNotificationSettingsSheet()
                    .environmentObject(inbox)
            }
        }
    }

    private func copyableCommandRow(label: String, command: String) -> some View {
        Button {
            UIPasteboard.general.string = command
            inbox.showToast("已复制命令", detail: label, style: .success)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PocketPalette.ink)
                    Text(command)
                        .font(.caption2.monospaced())
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Image(systemName: "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(PocketPalette.accent)
            }
        }
        .buttonStyle(.plain)
    }
}
