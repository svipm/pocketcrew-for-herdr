import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum SSHCredentialEntryMode: String, CaseIterable, Identifiable {
    case password = "密码"
    case privateKey = "私钥"

    var id: String { rawValue }
}

/// Focused sheet/view for adding or editing a single host profile.
/// Technical/advanced fields (Herdr CLI path, Companion port/token, noVNC paths) are neatly collapsed by default.
struct ConnectionSetupView: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss

    let initialEditingProfile: HostProfile?

    @State private var editingProfile: HostProfile?
    @State private var suppressCommandAutoReset = false
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var credentialMode: SSHCredentialEntryMode = .password
    @State private var password = ""
    @State private var privateKey = ""
    @State private var privateKeyFileName: String?
    @State private var existingCredentialKind: SSHCredentialEntryMode?

    @State private var integrationMode: HerdrIntegrationMode = .herdrCLI
    @State private var remoteShell: RemoteShellKind = .posix
    @State private var herdrCommand = "herdr"

    @State private var companionEnabled = false
    @State private var companionPort = "47821"
    @State private var companionToken = ""

    @State private var screenMode: RemoteScreenMode = .sshTunnelNoVNC
    @State private var screenRemoteHost = "127.0.0.1"
    @State private var screenRemotePort = "6080"
    @State private var screenPath = "/vnc.html"
    @State private var screenDirectURL = ""
    @State private var vncPassword = ""
    @State private var clearExistingVNCPassword = false

    @State private var showAdvanced = false
    @State private var isPickingKey = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(initialEditingProfile: HostProfile? = nil) {
        self.initialEditingProfile = initialEditingProfile
    }

    var body: some View {
        Form {
            Section("基本信息") {
                TextField("电脑名称（如：工作 Mac / 台式 Windows）", text: $name)
                    .textContentType(.name)
                TextField("主机地址（局域网 IP 或 Tailscale IP）", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("SSH 用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Text("SSH 端口")
                    Spacer()
                    TextField("22", text: $port)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                Picker("电脑系统", selection: $remoteShell) {
                    ForEach(RemoteShellKind.allCases) { shell in
                        Text(shell.localizedTitle).tag(shell)
                    }
                }
            }

            Section("SSH 身份验证") {
                Picker("验证方式", selection: $credentialMode) {
                    ForEach(SSHCredentialEntryMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                switch credentialMode {
                case .password:
                    SecureField(
                        editingProfile == nil
                            ? "输入 SSH 登录密码"
                            : (existingCredentialKind == .password ? "已保存钥匙串密码（留空保留）" : "输入新的 SSH 密码"),
                        text: $password
                    )
                    .textContentType(.password)
                case .privateKey:
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            isPickingKey = true
                        } label: {
                            Label(
                                privateKeyFileName
                                    ?? (editingProfile == nil
                                        ? "选择 OpenSSH 私钥文件"
                                        : (existingCredentialKind == .privateKey
                                            ? "已保存钥匙串私钥（点击可更换）"
                                            : "选择新的 OpenSSH 私钥文件")),
                                systemImage: "key.horizontal"
                            )
                        }
                        Text("支持未加密的 Ed25519 / ECDSA 私钥，保存在系统钥匙串中。")
                            .font(.caption2)
                            .foregroundStyle(PocketPalette.muted)
                    }
                }
            }

            Section {
                DisclosureGroup("高级设置（后台伴侣 / Herdr / 远程屏幕）", isExpanded: $showAdvanced) {
                    Toggle("启用 PocketCrew 后台伴侣（实时流）", isOn: $companionEnabled)
                        .tint(PocketPalette.accent)

                    if companionEnabled {
                        HStack {
                            Text("伴侣端口")
                            Spacer()
                            TextField("47821", text: $companionPort)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                        SecureField(
                            editingProfile?.companion.tokenCredentialID != nil
                                ? "伴侣认证令牌（已保存，留空保留）"
                                : "输入电脑 ~/.pocketcrew/host.json 中的 token",
                            text: $companionToken
                        )
                    }

                    Picker("Herdr 接入方式", selection: $integrationMode) {
                        ForEach(HerdrIntegrationMode.allCases) { mode in
                            Text(mode.localizedTitle).tag(mode)
                        }
                    }
                    .onChange(of: integrationMode) { _, newValue in
                        if suppressCommandAutoReset {
                            suppressCommandAutoReset = false
                            return
                        }
                        herdrCommand = newValue.defaultCommand
                    }

                    TextField(
                        integrationMode == .herdrCLI ? "Herdr 命令路径（默认 herdr）" : "Herdr Core 命令（默认 hc connect）",
                        text: $herdrCommand
                    )
                    .font(.callout.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    Picker("远程屏幕模式", selection: $screenMode) {
                        ForEach(RemoteScreenMode.allCases) { mode in
                            Text(mode.localizedTitle).tag(mode)
                        }
                    }

                    if screenMode == .sshTunnelNoVNC {
                        TextField("noVNC 主机（默认 127.0.0.1）", text: $screenRemoteHost)
                            .font(.callout.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("noVNC 端口（默认 6080）", text: $screenRemotePort)
                            .keyboardType(.numberPad)
                        TextField("入口路径（默认 /vnc.html）", text: $screenPath)
                            .font(.callout.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        vncPasswordField
                    } else if screenMode == .directURL {
                        TextField("https://your-pc.tailnet.ts.net/vnc.html", text: $screenDirectURL)
                            .font(.callout.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        vncPasswordField
                    }
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(PocketPalette.danger)
                }
            }

            Section {
                Button {
                    saveProfile(connectImmediately: true)
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView().padding(.trailing, 6)
                        }
                        Text(editingProfile == nil ? "保存并立即连接" : "保存更新并重连")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(isSaving || !canSave)

                Button {
                    saveProfile(connectImmediately: false)
                } label: {
                    HStack {
                        Spacer()
                        Text("仅保存配置")
                        Spacer()
                    }
                }
                .disabled(isSaving || !canSave)
            }
        }
        .navigationTitle(editingProfile == nil ? "添加电脑" : "编辑电脑")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("取消") { dismiss() }
            }
        }
        .fileImporter(
            isPresented: $isPickingKey,
            allowedContentTypes: [.data, .plainText, .item],
            allowsMultipleSelection: false
        ) { result in
            handlePickedPrivateKey(result)
        }
        .onAppear {
            if let initialEditingProfile, editingProfile == nil {
                loadForEditing(initialEditingProfile)
            }
        }
        .task(id: initialEditingProfile?.id) {
            guard let profile = initialEditingProfile else { return }
            if let saved = try? await inbox.credentialStore.load(id: profile.credentialID) {
                switch saved {
                case .password:
                    existingCredentialKind = .password
                    credentialMode = .password
                case .privateKey:
                    existingCredentialKind = .privateKey
                    credentialMode = .privateKey
                }
            }
        }
    }

    @ViewBuilder
    private var vncPasswordField: some View {
        SecureField(
            editingProfile?.remoteScreen.passwordCredentialID != nil
                ? "VNC 密码（已保存，留空保留）"
                : "VNC 密码（可选）",
            text: $vncPassword
        )
        if editingProfile?.remoteScreen.passwordCredentialID != nil {
            Toggle("清除已保存的 VNC 密码", isOn: $clearExistingVNCPassword)
                .font(.caption)
        }
    }

    private var canSave: Bool {
        let hasHost = !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasUser = !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let validPort = UInt16(port.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        let hasCred: Bool
        if editingProfile != nil {
            hasCred = true
        } else {
            switch credentialMode {
            case .password: hasCred = !password.isEmpty
            case .privateKey: hasCred = !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        return hasHost && hasUser && validPort && hasCred
    }

    private func loadForEditing(_ profile: HostProfile) {
        editingProfile = profile
        suppressCommandAutoReset = true
        name = profile.name
        host = profile.hostname
        port = String(profile.port)
        username = profile.username
        integrationMode = profile.integrationMode
        remoteShell = profile.remoteShell
        herdrCommand = profile.herdrCommand
        companionEnabled = profile.companion.enabled
        companionPort = String(profile.companion.remotePort)
        screenMode = profile.remoteScreen.mode
        screenRemoteHost = profile.remoteScreen.remoteHost
        screenRemotePort = String(profile.remoteScreen.remotePort)
        screenPath = profile.remoteScreen.path
        screenDirectURL = profile.remoteScreen.directURLString
    }

    private func handlePickedPrivateKey(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                _ = try OpenSSHPrivateKeyParser.parse(text)
                privateKey = text
                privateKeyFileName = url.lastPathComponent
                errorMessage = nil
            } catch {
                errorMessage = "读取私钥失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            errorMessage = "选择私钥失败：\(error.localizedDescription)"
        }
    }

    private func saveProfile(connectImmediately: Bool) {
        guard let parsedPort = UInt16(port.trimmingCharacters(in: .whitespacesAndNewlines)), parsedPort > 0 else {
            errorMessage = "请输入有效的 SSH 端口（1–65535）。"
            return
        }

        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? trimmedHost : trimmedName
        let parsedScreenPort = UInt16(screenRemotePort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 6080
        let parsedCompanionPort = UInt16(companionPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 47821

        isSaving = true
        errorMessage = nil

        Task {
            defer { isSaving = false }
            do {
                let existing = editingProfile
                let credID = existing?.credentialID ?? UUID()

                let newSSHCredential: SSHCredential?
                switch credentialMode {
                case .password:
                    newSSHCredential = password.isEmpty ? nil : .password(password)
                case .privateKey:
                    let trimmedKey = privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedKey.isEmpty {
                        newSSHCredential = nil
                    } else {
                        _ = try OpenSSHPrivateKeyParser.parse(trimmedKey)
                        newSSHCredential = .privateKey(trimmedKey)
                    }
                }

                if let newSSHCredential {
                    try await inbox.credentialStore.save(newSSHCredential, id: credID)
                } else if existing == nil {
                    errorMessage = "请提供 SSH 密码或私钥。"
                    return
                }

                // VNC Password handling
                var vncCredID = existing?.remoteScreen.passwordCredentialID
                if clearExistingVNCPassword, let oldID = vncCredID {
                    try? await inbox.credentialStore.delete(id: oldID)
                    vncCredID = nil
                } else if !vncPassword.isEmpty {
                    let targetID = vncCredID ?? UUID()
                    try await inbox.credentialStore.save(.password(vncPassword), id: targetID)
                    vncCredID = targetID
                }

                // Companion Token handling
                var companionTokenID = existing?.companion.tokenCredentialID
                let trimmedToken = companionToken.trimmingCharacters(in: .whitespacesAndNewlines)
                if companionEnabled && !trimmedToken.isEmpty {
                    let targetID = companionTokenID ?? UUID()
                    try await inbox.credentialStore.save(.password(trimmedToken), id: targetID)
                    companionTokenID = targetID
                }

                let screenConfig = RemoteScreenConfiguration(
                    mode: screenMode,
                    remoteHost: screenRemoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "127.0.0.1"
                        : screenRemoteHost.trimmingCharacters(in: .whitespacesAndNewlines),
                    remotePort: parsedScreenPort,
                    path: screenPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "/vnc.html"
                        : screenPath.trimmingCharacters(in: .whitespacesAndNewlines),
                    directURLString: screenDirectURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    passwordCredentialID: screenMode == .disabled ? nil : vncCredID
                )
                try screenConfig.validate()

                let endpointChanged = existing != nil
                    && (existing?.hostname.caseInsensitiveCompare(trimmedHost) != .orderedSame || existing?.port != parsedPort)

                let profile = HostProfile(
                    id: existing?.id ?? UUID(),
                    name: displayName,
                    hostname: trimmedHost,
                    port: parsedPort,
                    username: trimmedUser,
                    credentialID: credID,
                    trustedHostKeyFingerprint: endpointChanged ? nil : existing?.trustedHostKeyFingerprint,
                    integrationMode: integrationMode,
                    remoteShell: remoteShell,
                    herdrCommand: herdrCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? integrationMode.defaultCommand
                        : herdrCommand.trimmingCharacters(in: .whitespacesAndNewlines),
                    remoteScreen: screenConfig,
                    companion: HostCompanionConfiguration(
                        enabled: companionEnabled,
                        remotePort: parsedCompanionPort,
                        tokenCredentialID: companionEnabled ? companionTokenID : existing?.companion.tokenCredentialID
                    )
                )
                try profile.validate()
                try await inbox.profileStore.save(profile)
                await inbox.loadSavedProfiles(autoConnectIfPossible: false)
                inbox.showToast("已保存 \(profile.name)", style: .success)

                if connectImmediately {
                    dismiss()
                    await inbox.connect(to: profile)
                } else {
                    dismiss()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
