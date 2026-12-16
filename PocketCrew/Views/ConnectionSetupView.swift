import SwiftUI
import UniformTypeIdentifiers

private enum SSHCredentialEntryMode: String, CaseIterable, Identifiable {
    case password = "密码"
    case privateKey = "私钥"

    var id: String { rawValue }
}

struct ConnectionSetupView: View {
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var credentialMode: SSHCredentialEntryMode = .password
    @State private var password = ""
    @State private var privateKey = ""
    @State private var privateKeyFileName: String?
    @State private var isPickingKey = false
    @State private var profiles: [HostProfile] = []
    @State private var isSaving = false
    @State private var message: String?

    private let profileStore = HostProfileStore()
    private let credentialStore = KeychainCredentialStore()

    var body: some View {
        Form {
            Section {
                Label("直接连接电脑", systemImage: "lock.shield")
                    .font(.headline)
                    .foregroundStyle(PocketPalette.accent)
                Text("PocketCrew 计划通过 SSH 直接连接你的电脑，无需 PocketCrew 账号或云端中转。当前版本尚未启用实际连接。")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }

            if !profiles.isEmpty {
                Section("已保存的电脑") {
                    ForEach(profiles) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(profile.name, systemImage: "desktopcomputer")
                                .font(.subheadline.weight(.semibold))
                            Text("\(profile.username)@\(profile.hostname):\(profile.port)")
                                .font(.caption.monospaced())
                                .foregroundStyle(PocketPalette.muted)
                            Text("仅保存在本机 · 尚未连接")
                                .font(.caption2)
                                .foregroundStyle(PocketPalette.amber)
                        }
                        .padding(.vertical, 3)
                    }
                    .onDelete(perform: deleteProfiles)
                }
            }

            Section("电脑信息") {
                TextField("电脑名称（例如：工作电脑）", text: $name)
                    .textContentType(.name)
                TextField("主机名、IP 地址或 Tailscale 地址", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("SSH 用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("端口", text: $port)
                    .keyboardType(.numberPad)
            }

            Section("SSH 身份验证") {
                Picker("验证方式", selection: $credentialMode) {
                    ForEach(SSHCredentialEntryMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                switch credentialMode {
                case .password:
                    SecureField("SSH 密码", text: $password)
                        .textContentType(.password)
                case .privateKey:
                    VStack(alignment: .leading, spacing: 7) {
                        Button {
                            isPickingKey = true
                        } label: {
                            Label(privateKeyFileName ?? "选择私钥文件", systemImage: "key.horizontal")
                        }
                        Text("请选择未加密的 OpenSSH 私钥。目前暂不支持带密码短语的私钥。私钥将保存在系统钥匙串中。")
                            .font(.caption2)
                            .foregroundStyle(PocketPalette.muted)
                    }
                }
            }

            Section {
                Label("目前仅保存配置", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                Text("电脑信息保存在本机，密码或私钥保存在钥匙串。当前尚未启用 SSH 主机验证和 Herdr 连接，因此保存后不会测试或连接电脑。")
                    .font(.caption)
                    .foregroundStyle(PocketPalette.muted)
            }

            Section {
                Button(action: saveProfile) {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                                .padding(.trailing, 6)
                        }
                        Text("保存电脑配置")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(isSaving || !canSave)
            }
        }
        .navigationTitle("添加电脑")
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
        .alert("电脑配置", isPresented: messageIsPresented) {
            Button("好", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var canSave: Bool {
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let numericPort = UInt16(port), numericPort > 0 else { return false }
        switch credentialMode {
        case .password: return !password.isEmpty
        case .privateKey: return privateKey.contains("BEGIN OPENSSH PRIVATE KEY")
        }
    }

    private var messageIsPresented: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private func saveProfile() {
        guard canSave, let numericPort = UInt16(port) else { return }
        isSaving = true
        Task {
            let credentialID = UUID()
            let credential: SSHCredential
            switch credentialMode {
            case .password: credential = .password(password)
            case .privateKey: credential = .privateKey(privateKey)
            }

            do {
                let profile = HostProfile(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? host.trimmingCharacters(in: .whitespacesAndNewlines)
                        : name.trimmingCharacters(in: .whitespacesAndNewlines),
                    hostname: host.trimmingCharacters(in: .whitespacesAndNewlines),
                    port: numericPort,
                    username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                    credentialID: credentialID
                )
                try await credentialStore.save(credential, id: credentialID)
                do {
                    try await profileStore.save(profile)
                } catch {
                    try? await credentialStore.delete(id: credentialID)
                    throw error
                }
                await reloadProfiles()
                password = ""
                privateKey = ""
                privateKeyFileName = nil
                host = ""
                username = ""
                name = ""
                message = "电脑配置已保存在本机。当前版本尚未测试或连接电脑。"
            } catch {
                message = "保存电脑配置失败：\(error.localizedDescription)"
            }
            isSaving = false
        }
    }

    private func reloadProfiles() async {
        do {
            profiles = try await profileStore.profiles()
        } catch {
            message = "读取已保存的电脑失败：\(error.localizedDescription)"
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
                    try await credentialStore.delete(id: profile.credentialID)
                    try await profileStore.remove(id: profile.id)
                }
                await reloadProfiles()
            } catch {
                message = "删除电脑配置失败：\(error.localizedDescription)"
            }
        }
    }
}
