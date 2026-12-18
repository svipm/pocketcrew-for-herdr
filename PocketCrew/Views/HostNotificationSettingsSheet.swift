import SwiftUI

struct HostNotificationSettingsSheet: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = true
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var loadError: String?
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var enabled = false
    @State private var provider: HostNotificationProvider = .webhook
    @State private var endpointURL = ""
    @State private var topic = ""
    @State private var bearerToken = ""
    @State private var hasBearerToken = false
    @State private var clearBearerToken = false
    @State private var events: Set<String> = []
    @State private var cooldownSeconds = 30

    private let eventOptions: [(String, String)] = [
        ("needs_approval", "需要审批"),
        ("completed", "任务完成"),
        ("error", "异常错误")
    ]

    var body: some View {
        NavigationStack {
            Form {
                if !inbox.isLive || !inbox.supportsHostCompanion {
                    Section {
                        Label("请先连接启用 Host Companion 的电脑，再配置 Agent 通知提醒。", systemImage: "link.badge.plus")
                            .foregroundStyle(PocketPalette.muted)
                    }
                } else if isLoading {
                    Section { ProgressView("正在读取通知配置…") }
                } else {
                    Section("通知提醒") {
                        Toggle("启用通知", isOn: $enabled)
                            .tint(PocketPalette.accent)

                        Picker("通知渠道", selection: $provider) {
                            Text("Webhook").tag(HostNotificationProvider.webhook)
                            Text("Bark").tag(HostNotificationProvider.bark)
                            Text("ntfy").tag(HostNotificationProvider.ntfy)
                        }

                        TextField(endpointPlaceholder, text: $endpointURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        if provider == .ntfy {
                            TextField("Topic（如 pocketcrew-alerts，可选）", text: $topic)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        SecureField(
                            hasBearerToken && bearerToken.isEmpty ? "已配置 Bearer Token（留空保持不变）" : "Bearer Token（可选）",
                            text: $bearerToken
                        )
                        if hasBearerToken {
                            Toggle("清除已保存的 Bearer Token", isOn: $clearBearerToken)
                                .tint(PocketPalette.accent)
                                .font(.subheadline)
                        }
                    }

                    Section("触发事件") {
                        ForEach(eventOptions, id: \.0) { key, label in
                            Toggle(label, isOn: Binding(
                                get: { events.contains(key) },
                                set: { isOn in
                                    if isOn { events.insert(key) } else { events.remove(key) }
                                }
                            ))
                            .tint(PocketPalette.accent)
                        }
                    }

                    Section("发送频率") {
                        Stepper(value: $cooldownSeconds, in: 0...3_600, step: 5) {
                            HStack {
                                Text("冷却时间")
                                Spacer()
                                Text("\(cooldownSeconds) 秒")
                                    .foregroundStyle(PocketPalette.muted)
                                    .monospacedDigit()
                            }
                        }
                        Text("同一事件在冷却时间内只发送一次通知（支持 0–3600 秒）。")
                            .font(.caption)
                            .foregroundStyle(PocketPalette.muted)
                    }

                    Section {
                        Button {
                            Task { await save() }
                        } label: {
                            HStack {
                                Spacer()
                                if isSaving { ProgressView() } else { Text("保存配置").fontWeight(.semibold) }
                                Spacer()
                            }
                        }
                        .disabled(isSaving || isTesting)

                        Button {
                            Task { await sendTest() }
                        } label: {
                            HStack {
                                Spacer()
                                if isTesting { ProgressView() } else { Text("发送测试通知") }
                                Spacer()
                            }
                        }
                        .disabled(isSaving || isTesting)
                    }

                    if let statusMessage {
                        Section {
                            Label(statusMessage, systemImage: statusIsError ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(statusIsError ? PocketPalette.danger : PocketPalette.success)
                        }
                    }
                }

                if let loadError {
                    Section {
                        Text(loadError).foregroundStyle(PocketPalette.danger)
                        Button("重试") { Task { await load() } }
                    }
                }
            }
            .navigationTitle("通知提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    @MainActor
    private func load() async {
        guard inbox.isLive, inbox.supportsHostCompanion else {
            isLoading = false
            return
        }
        isLoading = true
        loadError = nil
        do {
            let config = try await inbox.fetchNotificationConfig()
            enabled = config.enabled
            provider = config.provider
            endpointURL = config.endpointUrl
            topic = config.topic
            hasBearerToken = config.hasBearerToken
            bearerToken = ""
            clearBearerToken = false
            events = Set(config.events)
            cooldownSeconds = min(max(0, config.cooldownSeconds), 3_600)
        } catch {
            loadError = "读取通知配置失败：\(error.localizedDescription)"
        }
        isLoading = false
    }

    private var endpointPlaceholder: String {
        switch provider {
        case .webhook: return "https://hooks.example.com/notify"
        case .bark: return "https://api.day.app/<你的设备 Key>"
        case .ntfy: return "https://ntfy.sh"
        }
    }

    @MainActor
    private func save(showSuccessStatus: Bool = true) async -> Bool {
        isSaving = true
        if showSuccessStatus { statusMessage = nil }
        defer { isSaving = false }
        do {
            let update = HostNotificationConfigUpdate(
                enabled: enabled,
                provider: provider,
                endpointUrl: endpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
                topic: provider == .ntfy ? topic.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                bearerToken: bearerToken.isEmpty ? nil : bearerToken,
                clearBearerToken: clearBearerToken,
                events: eventOptions.map(\.0).filter { events.contains($0) },
                cooldownSeconds: min(max(0, cooldownSeconds), 3_600)
            )
            let config = try await inbox.updateNotificationConfig(update)
            hasBearerToken = config.hasBearerToken
            bearerToken = ""
            clearBearerToken = false
            if showSuccessStatus {
                statusIsError = false
                statusMessage = "通知配置已保存"
                PocketHaptics.notify(.success)
            }
            return true
        } catch {
            statusIsError = true
            statusMessage = "保存失败：\(error.localizedDescription)"
            PocketHaptics.notify(.error)
            return false
        }
    }

    @MainActor
    private func sendTest() async {
        isTesting = true
        statusMessage = nil
        defer { isTesting = false }
        // Persist current form edits before sending the test notification so users don't test stale config.
        let saved = await save(showSuccessStatus: false)
        guard saved else { return }
        do {
            let result = try await inbox.sendNotificationTest(
                title: "PocketCrew 测试通知",
                body: "通知渠道配置正常。"
            )
            statusIsError = !result.ok
            statusMessage = result.ok ? "测试通知已发送（\(result.provider)）" : "测试通知失败：\(result.message)"
            PocketHaptics.notify(result.ok ? .success : .error)
        } catch {
            statusIsError = true
            statusMessage = "发送失败：\(error.localizedDescription)"
            PocketHaptics.notify(.error)
        }
    }
}

