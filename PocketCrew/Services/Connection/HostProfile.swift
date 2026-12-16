import Foundation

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
            guard let url = URL(string: directURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = url.scheme?.lowercased() else {
                return false
            }
            return scheme == "https" || scheme == "http"
        }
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
            guard let url = URL(string: directURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "https" || scheme == "http"),
                  url.host != nil else {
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
    var herdrCommand: String
    var remoteScreen: RemoteScreenConfiguration

    init(
        id: UUID = UUID(),
        name: String,
        hostname: String,
        port: UInt16 = 22,
        username: String,
        credentialID: UUID = UUID(),
        trustedHostKeyFingerprint: String? = nil,
        herdrCommand: String = "hc connect",
        remoteScreen: RemoteScreenConfiguration = RemoteScreenConfiguration()
    ) {
        self.id = id
        self.name = name
        self.hostname = hostname
        self.port = port
        self.username = username
        self.credentialID = credentialID
        self.trustedHostKeyFingerprint = trustedHostKeyFingerprint
        self.herdrCommand = herdrCommand
        self.remoteScreen = remoteScreen
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case hostname
        case port
        case username
        case credentialID
        case trustedHostKeyFingerprint
        case herdrCommand
        case remoteScreen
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
        herdrCommand = try container.decodeIfPresent(String.self, forKey: .herdrCommand) ?? "hc connect"
        remoteScreen = try container.decodeIfPresent(RemoteScreenConfiguration.self, forKey: .remoteScreen)
            ?? RemoteScreenConfiguration(mode: .disabled)
    }

    var effectiveHerdrCommand: String {
        let trimmed = herdrCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "hc connect" : trimmed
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
