import Foundation

enum HerdrIntegrationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case herdrCLI
    case herdrCore

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .herdrCLI: return "Herdr CLI（推荐）"
        case .herdrCore: return "Herdr Core（hc connect）"
        }
    }

    var defaultCommand: String {
        switch self {
        case .herdrCLI: return "herdr"
        case .herdrCore: return "hc connect"
        }
    }
}

enum RemoteShellKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case posix
    case powerShell

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .posix: return "macOS / Linux（POSIX）"
        case .powerShell: return "Windows PowerShell"
        }
    }
}

enum RemoteScreenMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case sshTunnelNoVNC
    case directURL

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .disabled: return "关闭"
        case .sshTunnelNoVNC: return "SSH 隧道（noVNC，推荐）"
        case .directURL: return "Tailscale HTTPS 地址"
        }
    }
}

struct RemoteScreenConfiguration: Codable, Equatable, Sendable {
    var mode: RemoteScreenMode
    var remoteHost: String
    var remotePort: UInt16
    var path: String
    var directURLString: String
    var passwordCredentialID: UUID?

    init(
        mode: RemoteScreenMode = .sshTunnelNoVNC,
        remoteHost: String = "127.0.0.1",
        remotePort: UInt16 = 6080,
        path: String = "/vnc.html",
        directURLString: String = "",
        passwordCredentialID: UUID? = nil
    ) {
        self.mode = mode
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.path = path
        self.directURLString = directURLString
        self.passwordCredentialID = passwordCredentialID
    }

    var isEnabled: Bool {
        switch mode {
        case .disabled:
            return false
        case .sshTunnelNoVNC:
            return !remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && remotePort > 0
        case .directURL:
            return normalizedDirectURL != nil
        }
    }

    /// A validated HTTPS noVNC URL with automatic connection enabled.
    var normalizedDirectURL: URL? {
        guard mode == .directURL,
              let rawURL = URL(string: directURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
              var components = URLComponents(url: rawURL, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        var items = components.queryItems ?? []
        if let index = items.firstIndex(where: { $0.name == "autoconnect" }) {
            items[index].value = "1"
        } else {
            items.append(URLQueryItem(name: "autoconnect", value: "1"))
        }
        if !items.contains(where: { $0.name == "resize" }) {
            items.append(URLQueryItem(name: "resize", value: "scale"))
        }
        components.queryItems = items
        return components.url
    }

    var normalizedPath: String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/vnc.html" }
        return trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
    }

    func validate() throws {
        switch mode {
        case .disabled:
            return
        case .sshTunnelNoVNC:
            guard !remoteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  remotePort > 0 else {
                throw HostProfileError.invalidRemoteScreenFields
            }
        case .directURL:
            guard normalizedDirectURL != nil else {
                throw HostProfileError.invalidRemoteScreenFields
            }
        }
    }
}

struct HostProfile: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var hostname: String
    var port: UInt16
    var username: String
    var credentialID: UUID
    var trustedHostKeyFingerprint: String?
    var integrationMode: HerdrIntegrationMode
    var remoteShell: RemoteShellKind
    var herdrCommand: String
    var remoteScreen: RemoteScreenConfiguration
    var companion: HostCompanionConfiguration

    init(
        id: UUID = UUID(),
        name: String,
        hostname: String,
        port: UInt16 = 22,
        username: String,
        credentialID: UUID = UUID(),
        trustedHostKeyFingerprint: String? = nil,
        integrationMode: HerdrIntegrationMode = .herdrCLI,
        remoteShell: RemoteShellKind = .posix,
        herdrCommand: String? = nil,
        remoteScreen: RemoteScreenConfiguration = RemoteScreenConfiguration(),
        companion: HostCompanionConfiguration = HostCompanionConfiguration()
    ) {
        self.id = id
        self.name = name
        self.hostname = hostname
        self.port = port
        self.username = username
        self.credentialID = credentialID
        self.trustedHostKeyFingerprint = trustedHostKeyFingerprint
        self.integrationMode = integrationMode
        self.remoteShell = remoteShell
        self.herdrCommand = herdrCommand ?? integrationMode.defaultCommand
        self.remoteScreen = remoteScreen
        self.companion = companion
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case hostname
        case port
        case username
        case credentialID
        case trustedHostKeyFingerprint
        case integrationMode
        case remoteShell
        case herdrCommand
        case remoteScreen
        case companion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        hostname = try container.decode(String.self, forKey: .hostname)
        port = try container.decode(UInt16.self, forKey: .port)
        username = try container.decode(String.self, forKey: .username)
        credentialID = try container.decode(UUID.self, forKey: .credentialID)
        trustedHostKeyFingerprint = try container.decodeIfPresent(String.self, forKey: .trustedHostKeyFingerprint)
        // Existing profiles were created for `hc connect`; keep those on Core
        // while newly created profiles default to the installed Herdr CLI.
        integrationMode = try container.decodeIfPresent(HerdrIntegrationMode.self, forKey: .integrationMode) ?? .herdrCore
        remoteShell = try container.decodeIfPresent(RemoteShellKind.self, forKey: .remoteShell) ?? .posix
        herdrCommand = try container.decodeIfPresent(String.self, forKey: .herdrCommand) ?? integrationMode.defaultCommand
        remoteScreen = try container.decodeIfPresent(RemoteScreenConfiguration.self, forKey: .remoteScreen)
            ?? RemoteScreenConfiguration(mode: .disabled)
        companion = try container.decodeIfPresent(HostCompanionConfiguration.self, forKey: .companion)
            ?? HostCompanionConfiguration()
    }

    var effectiveHerdrCommand: String {
        let trimmed = herdrCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? integrationMode.defaultCommand : trimmed
    }

    func validate() throws {
        guard !hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              port > 0 else {
            throw HostProfileError.invalidFields
        }
        try remoteScreen.validate()
    }
}

enum HostProfileError: Error, LocalizedError, Equatable {
    case invalidFields
    case invalidRemoteScreenFields
    case hostKeyChanged(expected: String, received: String)

    var errorDescription: String? {
        switch self {
        case .invalidFields:
            return "请输入主机名、用户名和有效端口。"
        case .invalidRemoteScreenFields:
            return "请检查远程屏幕的端口或地址配置。"
        case .hostKeyChanged(let expected, let received):
            return "SSH 主机密钥与已保存的值不一致（已保存：\(expected)，当前：\(received)）。请先核实电脑身份，再决定是否重置信任。"
        }
    }
}

enum HostKeyTrustDecision: Equatable, Sendable {
    case needsApproval(fingerprint: String)
    case trusted
}
