import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum SSHCredentialEntryMode: String, CaseIterable, Identifiable {
    case password = "密码"
    case privateKey = "私钥"

    var id: String { rawValue }
}

struct ConnectionSetupView: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss

    @State private var editingProfile: HostProfile?
    @State private var suppressCommandAutoReset = false
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var integrationMode: HerdrIntegrationMode = .herdrCLI
    @State private var remoteShell: RemoteShellKind = .posix
    @State private var herdrCommand = "herdr"
    @State private var credentialMode: SSHCredentialEntryMode = .password
    @State private var password = ""
    @State private var privateKey = ""
    @State private var privateKeyFileName: String?

    @State private var screenMode: RemoteScreenMode = .sshTunnelNoVNC
    @State private var screenRemoteHost = "127.0.0.1"
    @State private var screenRemotePort = "6080"
    @State private var screenPath = "/vnc.html"
    @State private var screenDirectURL = ""
    @State private var vncPassword = ""
    @State private var clearExistingVNCPassword = false

    @State private var isPickingKey = false
    @State private var showingQRScanner = false
    @State private var pairingText = ""
    @State private var profiles: [HostProfile] = []
    @State private var isSaving = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Label("局域网 / Tailscale SSH 直连", systemImage: "lock.shield")
                    .font(.headline)
                    .foregroundStyle(PocketPalette.accent)
                Text("通过局域网或 Tailscale 内网 SSH 直连你的电脑，无需账号或云端中转。首次连接会显示 SSH 主机指纹供你核对，并支持通过同一条 SSH 隧道打开远程电脑屏幕。")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }

            Section("一键配对（推荐）") {
                HStack(spacing: 10) {
                    Button {
                        showingQRScanner = true
                    } label: {
                        Label("扫二维码配对", systemImage: "qrcode.viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PocketPalette.accent)

                    Button {
                        let raw = UIPasteboard.general.string ?? ""
                        Task {
                            if await inbox.pairAndConnect(from: raw) {
                                dismiss()
                            }
                        }
                    } label: {
                        Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(PocketPalette.accent)
                }

                HStack(spacing: 8) {
                    TextField("或粘贴 pocketcrew://pair?... / JSON 配对码", text: $pairingText)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("导入并连接") {
                        let raw = pairingText
                        Task {
                            if await inbox.pairAndConnect(from: raw) {
                                pairingText = ""
                                dismiss()
                            }
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(pairingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Text("无需手动填写 IP、端口、私钥、指纹与 VNC 密码，扫码或粘贴配对信息即可直接保存并连接。")
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.muted)
            }

            if !profiles.isEmpty {
                Section("已保存的电脑") {
                    ForEach(profiles) { profile in
                        savedProfileRow(profile)
                    }
                    .onDelete(perform: deleteProfiles)
                }
            }

            if let editingProfile {
                Section {
                    HStack {
                        Label("正在编辑：\(editingProfile.name)", systemImage: "pencil.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PocketPalette.accent)
                        Spacer()
                        Button("取消编辑") {
                            resetForm()
                        }
                        .font(.caption.weight(.semibold))
                    }
                    Text("留空 SSH 密码或私钥将保留钥匙串中已保存的原有凭据。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
            }

            Section(editingProfile == nil ? "添加新电脑 · SSH 信息" : "编辑电脑 · SSH 信息") {
                TextField("电脑名称（例如：工作电脑）", text: $name)
                    .textContentType(.name)
                TextField("电脑 IP 或主机名（如 192.168.1.10 或 100.x.y.z）", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("SSH 用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("SSH 端口", text: $port)
                    .keyboardType(.numberPad)
            }

            Section("Herdr Agent 接入") {
                Picker("接入方式", selection: $integrationMode) {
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

                if integrationMode == .herdrCLI {
                    Picker("远端 Shell", selection: $remoteShell) {
                        ForEach(RemoteShellKind.allCases) { shell in
                            Text(shell.localizedTitle).tag(shell)
                        }
                    }
                    Text("通过 SSH 调用 Herdr CLI，读取正在运行的 Agent 并发送消息。SSH 用户需要与 Herdr 服务运行账户相同。")
                        .font(.caption)
                        .foregroundStyle(PocketPalette.muted)
                    Text("SSH 命令不会加载交互式 Shell 配置；如果找不到 herdr，请填写可执行文件的完整路径。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                } else {
                    Text("通过 hc connect 连接 Herdr Core 的终端 JSON-RPC 接口。")
                        .font(.caption)
                        .foregroundStyle(PocketPalette.muted)
                }

                TextField(
                    integrationMode == .herdrCLI ? "Herdr CLI 路径（默认 herdr）" : "Herdr Core 命令（默认 hc connect）",
                    text: $herdrCommand
                )
                    .font(.callout.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("SSH 身份验证") {
                Picker("验证方式", selection: $credentialMode) {
                    ForEach(SSHCredentialEntryMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                switch credentialMode {
                case .password:
                    SecureField(
                        editingProfile == nil ? "SSH 密码" : "SSH 密码（留空保留原凭据）",
                        text: $password
                    )
                        .textContentType(.password)
                case .privateKey:
                    VStack(alignment: .leading, spacing: 7) {
                        Button {
                            isPickingKey = true
                        } label: {
                            Label(
                                privateKeyFileName ?? (editingProfile == nil ? "选择私钥文件" : "选择新私钥文件（留空保留原凭据）"),
                                systemImage: "key.horizontal"
                            )
                        }
                        Text("请选择未加密的 OpenSSH Ed25519 或 ECDSA 私钥。私钥将保存在系统钥匙串中。")
                            .font(.caption2)
                            .foregroundStyle(PocketPalette.muted)
                    }
                }
            }

            Section("远程电脑屏幕（可选）") {
                Picker("屏幕连接方式", selection: $screenMode) {
                    ForEach(RemoteScreenMode.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }

                switch screenMode {
                case .disabled:
                    Text("仅控制 Herdr 智能体与终端，不开启远程桌面。")
                        .font(.caption)
                        .foregroundStyle(PocketPalette.muted)

                case .sshTunnelNoVNC:
                    TextField("电脑端目标地址（默认 127.0.0.1）", text: $screenRemoteHost)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("noVNC / websockify 端口（默认 6080）", text: $screenRemotePort)
                        .keyboardType(.numberPad)
                    TextField("入口路径（默认 /vnc.html）", text: $screenPath)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(
                        editingProfile?.remoteScreen.passwordCredentialID != nil
                            ? "VNC 密码（已保存，留空保留）"
                            : "VNC 密码（可选，保存在钥匙串）",
                        text: $vncPassword
                    )
                    if editingProfile?.remoteScreen.passwordCredentialID != nil {
                        Toggle("清除已保存的 VNC 密码", isOn: $clearExistingVNCPassword)
                            .font(.caption)
                    }
                    Text("通过已建立的 SSH 隧道将本机端口转发到电脑的 127.0.0.1:\(screenRemotePort)，电脑无需额外对外开放 VNC 端口。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)

                case .directURL:
                    TextField("https://your-pc.tailnet.ts.net/vnc.html", text: $screenDirectURL)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField(
                        editingProfile?.remoteScreen.passwordCredentialID != nil
                            ? "VNC 密码（已保存，留空保留）"
                            : "VNC 密码（可选，保存在钥匙串）",
                        text: $vncPassword
                    )
                    if editingProfile?.remoteScreen.passwordCredentialID != nil {
                        Toggle("清除已保存的 VNC 密码", isOn: $clearExistingVNCPassword)
                            .font(.caption)
                    }
                    Text("适合电脑已使用 `tailscale serve` 挂载 noVNC HTTPS 服务的场景。")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                }
            }

            Section {
                Button {
                    saveProfile(connectImmediately: true)
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                                .padding(.trailing, 6)
                        }
                        Text(editingProfile == nil ? "保存并立即连接" : "更新并重新连接")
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
                        Text(editingProfile == nil ? "仅保存配置" : "仅保存修改")
                        Spacer()
                    }
                }
                .disabled(isSaving || !canSave)
            }
        }
        .navigationTitle("电脑与连接")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reloadProfiles() }
        .onChange(of: credentialMode) { _, mode in
            switch mode {
            case .password:
                privateKey = ""
                privateKeyFileName = nil
            case .privateKey:
                password = ""
            }
        }
        .fileImporter(isPresented: $isPickingKey, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            importPrivateKey(result)
        }
        .sheet(isPresented: $showingQRScanner) {
            QRCodeScannerSheet { scannedCode in
                Task {
                    if await inbox.pairAndConnect(from: scannedCode) {
                        dismiss()
                    }
                }
            }
        }
        .alert("电脑配置", isPresented: messageIsPresented) {
            Button("好", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    @ViewBuilder
    private func savedProfileRow(_ profile: HostProfile) -> some View {
        let isCurrentConnected = inbox.isLive && inbox.activeProfile?.id == profile.id
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(profile.name, systemImage: "desktopcomputer")
                        .font(.subheadline.weight(.semibold))
                    Text("\(profile.username)@\(profile.hostname):\(profile.port)")
                        .font(.caption.monospaced())
                        .foregroundStyle(PocketPalette.muted)
                }
                Spacer()
                if isCurrentConnected {
                    Text("已连接")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PocketPalette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(PocketPalette.accent.opacity(0.12), in: Capsule())
                }
            }

            HStack(spacing: 8) {
                if profile.trustedHostKeyFingerprint != nil {
                    Label("已验证指纹", systemImage: "checkmark.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.accent)
                } else {
                    Label("首次连接需确认指纹", systemImage: "exclamationmark.shield")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.amber)
                }

                if profile.remoteScreen.isEnabled {
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(PocketPalette.muted)
                    Label(
                        profile.remoteScreen.mode == .sshTunnelNoVNC ? "SSH 隧道屏幕" : "HTTPS 屏幕",
                        systemImage: "display"
                    )
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.muted)
                }

                Text("·")
                    .font(.caption2)
                    .foregroundStyle(PocketPalette.muted)
                Text(profile.integrationMode == .herdrCLI ? "CLI" : "Core")
                    .font(.caption2.monospaced())
                    .foregroundStyle(PocketPalette.muted)
            }

            HStack(spacing: 10) {
                if isCurrentConnected {
                    Button("断开连接") {
                        Task { await inbox.disconnect() }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)

                    if profile.remoteScreen.isEnabled {
                        Button("打开屏幕") {
                            Task {
                                dismiss()
                                await inbox.openRemoteScreen()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(PocketPalette.accent)
                    }
                } else {
                    Button("连接") {
                        Task {
                            dismiss()
                            await inbox.connect(to: profile)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(PocketPalette.accent)
                }

                Button("编辑") {
                    beginEditing(profile)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)

                if profile.trustedHostKeyFingerprint != nil {
                    Button("重置指纹", role: .destructive) {
                        Task { await resetFingerprint(for: profile) }
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func beginEditing(_ profile: HostProfile) {
        editingProfile = profile
        name = profile.name
        host = profile.hostname
        port = String(profile.port)
        username = profile.username
        if integrationMode != profile.integrationMode {
            suppressCommandAutoReset = true
            integrationMode = profile.integrationMode
        }
        remoteShell = profile.remoteShell
        herdrCommand = profile.herdrCommand
        password = ""
        privateKey = ""
        privateKeyFileName = nil
        screenMode = profile.remoteScreen.mode
        screenRemoteHost = profile.remoteScreen.remoteHost
        screenRemotePort = String(profile.remoteScreen.remotePort)
        screenPath = profile.remoteScreen.path
        screenDirectURL = profile.remoteScreen.directURLString
        vncPassword = ""
        clearExistingVNCPassword = false
    }

    private func resetForm() {
        editingProfile = nil
        name = ""
        host = ""
        port = "22"
        username = ""
        if integrationMode != .herdrCLI {
            suppressCommandAutoReset = true
            integrationMode = .herdrCLI
        }
        remoteShell = .posix
        herdrCommand = HerdrIntegrationMode.herdrCLI.defaultCommand
        password = ""
        privateKey = ""
        privateKeyFileName = nil
        screenMode = .sshTunnelNoVNC
        screenRemoteHost = "127.0.0.1"
        screenRemotePort = "6080"
        screenPath = "/vnc.html"
        screenDirectURL = ""
        vncPassword = ""
        clearExistingVNCPassword = false
    }

    private var canSave: Bool {
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let numericPort = UInt16(port), numericPort > 0 else { return false }

        switch screenMode {
        case .disabled:
            break
        case .sshTunnelNoVNC:
            guard !screenRemoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let sPort = UInt16(screenRemotePort), sPort > 0 else { return false }
        case .directURL:
            guard let url = URL(string: screenDirectURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                  url.scheme?.lowercased() == "https",
                  let host = url.host,
                  !host.isEmpty else { return false }
        }

        if editingProfile != nil {
            switch credentialMode {
            case .password:
                return true
            case .privateKey:
                return privateKey.isEmpty || privateKey.contains("BEGIN OPENSSH PRIVATE KEY")
            }
        }

        switch credentialMode {
        case .password: return !password.isEmpty
        case .privateKey: return privateKey.contains("BEGIN OPENSSH PRIVATE KEY")
        }
    }

    private var messageIsPresented: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private func saveProfile(connectImmediately: Bool) {
        guard canSave, let numericPort = UInt16(port) else { return }
        isSaving = true
        let existing = editingProfile
        Task {
            let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)

            let credentialID = existing?.credentialID ?? UUID()
            let newCredential: SSHCredential?
            switch credentialMode {
            case .password:
                newCredential = password.isEmpty ? nil : .password(password)
            case .privateKey:
                newCredential = privateKey.isEmpty ? nil : .privateKey(privateKey)
            }

            let existingVNCID = existing?.remoteScreen.passwordCredentialID
            let shouldRemoveVNC = screenMode == .disabled || clearExistingVNCPassword
            let vncCredentialID: UUID?
            let newVNCPassword: String?
            if shouldRemoveVNC {
                vncCredentialID = nil
                newVNCPassword = nil
            } else if !vncPassword.isEmpty {
                vncCredentialID = existingVNCID ?? UUID()
                newVNCPassword = vncPassword
            } else {
                vncCredentialID = existingVNCID
                newVNCPassword = nil
            }

            // Reset host key trust if the SSH endpoint changed.
            let preservedFingerprint: String?
            if let existing,
               existing.hostname.caseInsensitiveCompare(trimmedHost) == .orderedSame,
               existing.port == numericPort {
                preservedFingerprint = existing.trustedHostKeyFingerprint
            } else {
                preservedFingerprint = nil
            }

            do {
                let screenConfig = RemoteScreenConfiguration(
                    mode: screenMode,
                    remoteHost: screenRemoteHost.trimmingCharacters(in: .whitespacesAndNewlines),
                    remotePort: UInt16(screenRemotePort) ?? 6080,
                    path: screenPath.trimmingCharacters(in: .whitespacesAndNewlines),
                    directURLString: screenDirectURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    passwordCredentialID: vncCredentialID
                )

                let profile = HostProfile(
                    id: existing?.id ?? UUID(),
                    name: trimmedName.isEmpty ? trimmedHost : trimmedName,
                    hostname: trimmedHost,
                    port: numericPort,
                    username: trimmedUser,
                    credentialID: credentialID,
                    trustedHostKeyFingerprint: preservedFingerprint,
                    integrationMode: integrationMode,
                    remoteShell: remoteShell,
                    herdrCommand: herdrCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? integrationMode.defaultCommand
                        : herdrCommand.trimmingCharacters(in: .whitespacesAndNewlines),
                    remoteScreen: screenConfig
                )

                let createdNewCredential = existing == nil
                if let newCredential {
                    try await inbox.credentialStore.save(newCredential, id: credentialID)
                }
                let createdNewVNCCredential = existingVNCID == nil && vncCredentialID != nil
                if let vncID = vncCredentialID, let newVNCPassword {
                    do {
                        try await inbox.credentialStore.save(.password(newVNCPassword), id: vncID)
                    } catch {
                        if createdNewCredential {
                            try? await inbox.credentialStore.delete(id: credentialID)
                        }
                        throw error
                    }
                }
                do {
                    try await inbox.profileStore.save(profile)
                } catch {
                    if createdNewCredential {
                        try? await inbox.credentialStore.delete(id: credentialID)
                    }
                    if createdNewVNCCredential, let vncID = vncCredentialID {
                        try? await inbox.credentialStore.delete(id: vncID)
                    }
                    throw error
                }

                if shouldRemoveVNC, let oldVNCID = existingVNCID {
                    try? await inbox.credentialStore.delete(id: oldVNCID)
                }

                await reloadProfiles()
                await inbox.loadSavedProfiles()
                resetForm()

                if connectImmediately {
                    isSaving = false
                    dismiss()
                    await inbox.connect(to: profile)
                    return
                } else {
                    message = existing == nil
                        ? "电脑配置已保存到本机和钥匙串，可在上方列表中点击连接。"
                        : "电脑配置已更新。"
                }
            } catch {
                message = "保存电脑配置失败：\(error.localizedDescription)"
            }
            isSaving = false
        }
    }

    private func reloadProfiles() async {
        do {
            profiles = try await inbox.profileStore.profiles()
        } catch {
            message = "读取已保存的电脑失败：\(error.localizedDescription)"
        }
    }

    private func resetFingerprint(for profile: HostProfile) async {
        do {
            try await inbox.profileStore.resetHostKey(for: profile.id)
            await reloadProfiles()
            await inbox.loadSavedProfiles()
            message = "已清除 \(profile.name) 的已信任指纹，下次连接时将重新确认。"
        } catch {
            message = "重置指纹失败：\(error.localizedDescription)"
        }
    }

    private func importPrivateKey(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard data.count <= 64 * 1024,
                  let key = String(data: data, encoding: .utf8),
                  key.contains("BEGIN OPENSSH PRIVATE KEY") else {
                message = "请选择小于 64 KB 的未加密 OpenSSH 私钥。"
                return
            }
            privateKey = key
            privateKeyFileName = url.lastPathComponent
        } catch {
            message = "读取私钥失败：\(error.localizedDescription)"
        }
    }

    private func deleteProfiles(at offsets: IndexSet) {
        let removed = offsets.map { profiles[$0] }
        Task {
            do {
                for profile in removed {
                    if editingProfile?.id == profile.id {
                        resetForm()
                    }
                    if inbox.activeProfile?.id == profile.id {
                        await inbox.disconnect()
                    }
                    try await inbox.credentialStore.delete(id: profile.credentialID)
                    if let vncID = profile.remoteScreen.passwordCredentialID {
                        try? await inbox.credentialStore.delete(id: vncID)
                    }
                    try await inbox.profileStore.remove(id: profile.id)
                }
                await reloadProfiles()
                await inbox.loadSavedProfiles()
            } catch {
                message = "删除电脑配置失败：\(error.localizedDescription)"
            }
        }
    }
}
