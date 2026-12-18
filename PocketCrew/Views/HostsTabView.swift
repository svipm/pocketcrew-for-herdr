import SwiftUI
import UIKit

struct HostsTabView: View {
    @EnvironmentObject private var inbox: InboxStore
    var onOpenSessions: () -> Void = {}

    @State private var showingQRScanner = false
    @State private var showingEditor = false
    @State private var showingNotificationSettings = false
    @State private var editingProfile: HostProfile?
    @State private var pairingText = ""

    var body: some View {
        NavigationStack {
            List {
                // Active Host Status & Quick Controls
                if let active = inbox.activeProfile {
                    Section("当前电脑") {
                        activeHostCard(active)
                    }
                }

                // Live Host Diagnostics (powered by pocketcrew-host /v1/doctor)
                if inbox.isLive && inbox.supportsHostCompanion {
                    Section {
                        if let diag = inbox.diagnostics {
                            ForEach(diag.checks) { check in
                                HStack(spacing: 10) {
                                    Image(systemName: checkSymbol(check.status))
                                        .foregroundStyle(checkColor(check.status))
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(check.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(PocketPalette.ink)
                                        Text(check.detail)
                                            .font(.caption)
                                            .foregroundStyle(PocketPalette.muted)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        } else {
                            HStack {
                                Text("点击右侧刷新运行电脑端环境自检")
                                    .font(.subheadline)
                                    .foregroundStyle(PocketPalette.muted)
                                Spacer()
                            }
                        }
                    } header: {
                        HStack {
                            Text("宿主机自检")
                            Spacer()
                            Button {
                                Task { await inbox.runDiagnostics(silent: false) }
                            } label: {
                                if inbox.isCheckingDiagnostics {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label("重新检测", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .disabled(inbox.isCheckingDiagnostics)
                        }
                    }

                    Section("双向剪贴板") {
                        HStack(spacing: 10) {
                            Button {
                                Task {
                                    if let text = await inbox.pullHostClipboard() {
                                        UIPasteboard.general.string = text
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.down.doc")
                                    Text("电脑 → 手机")
                                }
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(PocketPalette.accent)

                            Button {
                                let local = UIPasteboard.general.string ?? ""
                                guard !local.isEmpty else {
                                    inbox.showToast("iPhone 剪贴板为空", style: .warning)
                                    return
                                }
                                Task { await inbox.pushHostClipboard(local) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.up.doc")
                                    Text("手机 → 电脑")
                                }
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(PocketPalette.accent)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }

                    Section("Agent 通知提醒") {
                        Button {
                            showingNotificationSettings = true
                        } label: {
                            Label("配置通知渠道", systemImage: "bell.badge")
                        }
                    }
                }

                // Quick Pairing
                Section("添加或配对电脑") {
                    HStack(spacing: 10) {
                        Button {
                            showingQRScanner = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "qrcode.viewfinder")
                                Text("扫码一键配对")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(PocketPalette.accent)

                        Button {
                            let raw = UIPasteboard.general.string ?? ""
                            Task {
                                if await inbox.pairAndConnect(from: raw) {
                                    onOpenSessions()
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.on.clipboard")
                                Text("粘贴剪贴板")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(PocketPalette.accent)
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                    HStack(spacing: 8) {
                        TextField("粘贴 pocketcrew://pair?... 配对链接", text: $pairingText)
                            .font(.caption.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("导入") {
                            let raw = pairingText
                            Task {
                                if await inbox.pairAndConnect(from: raw) {
                                    pairingText = ""
                                    onOpenSessions()
                                }
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .disabled(pairingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button {
                        editingProfile = nil
                        showingEditor = true
                    } label: {
                        Label("手动添加 SSH 电脑", systemImage: "plus.circle")
                            .foregroundStyle(PocketPalette.accent)
                    }
                }

                // Saved Hosts
                if !inbox.savedProfiles.isEmpty {
                    Section("已保存的电脑（\(inbox.savedProfiles.count)）") {
                        ForEach(inbox.savedProfiles) { profile in
                            savedHostRow(profile)
                        }
                        .onDelete(perform: deleteProfiles)
                    }
                }
            }
            .navigationTitle("电脑")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingProfile = nil
                        showingEditor = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("手动添加电脑")
                }
            }
            .sheet(isPresented: $showingQRScanner) {
                QRCodeScannerSheet { code in
                    Task {
                        if await inbox.pairAndConnect(from: code) {
                            onOpenSessions()
                        }
                    }
                }
            }
            .sheet(isPresented: $showingEditor) {
                NavigationStack {
                    ConnectionSetupView(initialEditingProfile: editingProfile)
                        .environmentObject(inbox)
                }
            }
            .sheet(isPresented: $showingNotificationSettings) {
                HostNotificationSettingsSheet()
                    .environmentObject(inbox)
            }
        }
    }

    private func activeHostCard(_ profile: HostProfile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Image(systemName: profile.remoteShell == .powerShell ? "pc" : "laptopcomputer")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(profile.name)
                            .font(.headline)
                            .foregroundStyle(PocketPalette.ink)
                        Text(inbox.isLive ? (inbox.isRealtimeConnected ? "实时流" : "已连接") : "未连接")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(inbox.isLive ? PocketPalette.success : PocketPalette.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                (inbox.isLive ? PocketPalette.success : PocketPalette.muted).opacity(0.14),
                                in: Capsule()
                            )
                    }
                    Text("\(profile.username)@\(profile.hostname):\(profile.port) · \(inbox.activeBackendTitle)")
                        .font(.caption.monospaced())
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if inbox.isLive {
                    if inbox.canOpenRemoteScreen {
                        Button {
                            Task { await inbox.openRemoteScreen() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "display")
                                Text("远程屏幕")
                            }
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(PocketPalette.accent)
                    }

                    Button {
                        Task { await inbox.reconnectActiveHost() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                            Text("重连")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        Task { await inbox.disconnect() }
                    } label: {
                        Text("断开")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        Task {
                            await inbox.connect(to: profile)
                            if inbox.isLive { onOpenSessions() }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                            Text("立即连接")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PocketPalette.accent)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func savedHostRow(_ profile: HostProfile) -> some View {
        let isActive = inbox.activeProfile?.id == profile.id && inbox.isLive
        return HStack(spacing: 12) {
            Button {
                PocketHaptics.impact(.light)
                if isActive {
                    onOpenSessions()
                } else {
                    Task {
                        await inbox.connect(to: profile)
                        if inbox.isLive { onOpenSessions() }
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: profile.remoteShell == .powerShell ? "pc" : "laptopcomputer")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isActive ? PocketPalette.accent : PocketPalette.muted)
                        .frame(width: 34, height: 34)
                        .background(
                            (isActive ? PocketPalette.accent : PocketPalette.muted).opacity(0.11),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PocketPalette.ink)
                            if profile.companion.enabled {
                                Text("伴侣")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(PocketPalette.accent)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(PocketPalette.accent.opacity(0.12), in: Capsule())
                            }
                            if isActive {
                                Text("当前")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(PocketPalette.success)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(PocketPalette.success.opacity(0.14), in: Capsule())
                            }
                        }
                        Text("\(profile.username)@\(profile.hostname):\(profile.port)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(PocketPalette.muted)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    Task {
                        await inbox.connect(to: profile)
                        if inbox.isLive { onOpenSessions() }
                    }
                } label: {
                    Label(isActive ? "重新连接" : "连接此电脑", systemImage: "bolt")
                }
                Button {
                    editingProfile = profile
                    showingEditor = true
                } label: {
                    Label("编辑配置", systemImage: "pencil")
                }
                if profile.trustedHostKeyFingerprint != nil {
                    Button {
                        Task {
                            try? await inbox.profileStore.resetHostKey(for: profile.id)
                            await inbox.loadSavedProfiles()
                            inbox.showToast("已清除 \(profile.name) 的主机指纹", style: .info)
                        }
                    } label: {
                        Label("重置 SSH 主机指纹", systemImage: "key.slash")
                    }
                }
                Button(role: .destructive) {
                    deleteProfile(profile)
                } label: {
                    Label("删除电脑", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 19))
                    .foregroundStyle(PocketPalette.muted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
    }

    private func deleteProfiles(at offsets: IndexSet) {
        let targets = offsets.map { inbox.savedProfiles[$0] }
        for target in targets {
            deleteProfile(target)
        }
    }

    private func deleteProfile(_ profile: HostProfile) {
        Task {
            if inbox.activeProfile?.id == profile.id {
                await inbox.disconnect()
            }
            try? await inbox.credentialStore.delete(id: profile.credentialID)
            if let vncID = profile.remoteScreen.passwordCredentialID {
                try? await inbox.credentialStore.delete(id: vncID)
            }
            if let tokenID = profile.companion.tokenCredentialID {
                try? await inbox.credentialStore.delete(id: tokenID)
            }
            try? await inbox.profileStore.remove(id: profile.id)
            await inbox.loadSavedProfiles()
            inbox.showToast("已删除 \(profile.name)", style: .info)
        }
    }

    private func checkSymbol(_ status: String) -> String {
        switch status {
        case "ok": return "checkmark.circle.fill"
        case "warning": return "exclamationmark.triangle.fill"
        case "error": return "xmark.octagon.fill"
        default: return "info.circle.fill"
        }
    }

    private func checkColor(_ status: String) -> Color {
        switch status {
        case "ok": return PocketPalette.success
        case "warning": return PocketPalette.amber
        case "error": return PocketPalette.danger
        default: return PocketPalette.muted
        }
    }
}
