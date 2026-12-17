import Foundation

enum PairingPayloadError: Error, LocalizedError, Equatable {
    case emptyInput
    case invalidFormat
    case unsupportedVersion(Int)
    case missingRequiredFields
    case invalidCredential
    case invalidRemoteScreen

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "配对内容为空，请先复制电脑端生成的配对码或扫描二维码。"
        case .invalidFormat:
            return "无法识别配对信息。支持 `pocketcrew://pair?...` 链接、Base64 配对码或 JSON 配置。"
        case .unsupportedVersion(let version):
            return "不支持的配对协议版本（v\(version)），请更新 PocketCrew 后重试。"
        case .missingRequiredFields:
            return "配对信息缺少必要字段（主机地址、SSH 用户名或端口）。"
        case .invalidCredential:
            return "配对信息中未包含有效的 SSH 密码或 OpenSSH 私钥。"
        case .invalidRemoteScreen:
            return "配对信息中的远程屏幕配置无效，请检查端口或 HTTPS 地址。"
        }
    }
}

/// Portable pairing bundle scanned from a desktop QR code, pasted from clipboard,
/// or opened via `pocketcrew://pair?data=<base64url>` deep link.
struct PairingPayload: Codable, Equatable, Sendable {
    let version: Int
    let name: String?
    let host: String
    let port: UInt16?
    let username: String
    let password: String?
    let privateKey: String?
    let hostKeyFingerprint: String?
    let mode: String?
    let shell: String?
    let herdrCommand: String?
    let screenMode: String?
    let screenHost: String?
    let screenPort: UInt16?
    let screenPath: String?
    let screenDirectURL: String?
    let vncPassword: String?
    let companionPort: UInt16?
    let companionToken: String?

    enum CodingKeys: String, CodingKey {
        case version = "v"
        case name
        case host
        case port
        case username = "user"
        case password = "pw"
        case privateKey = "key"
        case hostKeyFingerprint = "fp"
        case mode
        case shell
        case herdrCommand = "cmd"
        case screenMode = "screen"
        case screenHost = "shost"
        case screenPort = "sport"
        case screenPath = "spath"
        case screenDirectURL = "surl"
        case vncPassword = "vncpw"
        case companionPort = "dport"
        case companionToken = "dtoken"
    }

    init(
        version: Int = 1,
        name: String? = nil,
        host: String,
        port: UInt16? = 22,
        username: String,
        password: String? = nil,
        privateKey: String? = nil,
        hostKeyFingerprint: String? = nil,
        mode: String? = "cli",
        shell: String? = "posix",
        herdrCommand: String? = nil,
        screenMode: String? = "tunnel",
        screenHost: String? = "127.0.0.1",
        screenPort: UInt16? = 6080,
        screenPath: String? = "/vnc.html",
        screenDirectURL: String? = nil,
        vncPassword: String? = nil,
        companionPort: UInt16? = nil,
        companionToken: String? = nil
    ) {
        self.version = version
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.privateKey = privateKey
        self.hostKeyFingerprint = hostKeyFingerprint
        self.mode = mode
        self.shell = shell
        self.herdrCommand = herdrCommand
        self.screenMode = screenMode
        self.screenHost = screenHost
        self.screenPort = screenPort
        self.screenPath = screenPath
        self.screenDirectURL = screenDirectURL
        self.vncPassword = vncPassword
        self.companionPort = companionPort
        self.companionToken = companionToken
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name)
        host = try c.decode(String.self, forKey: .host)
        port = try c.decodeIfPresent(UInt16.self, forKey: .port)
        username = try c.decode(String.self, forKey: .username)
        password = try c.decodeIfPresent(String.self, forKey: .password)
        privateKey = try c.decodeIfPresent(String.self, forKey: .privateKey)
        hostKeyFingerprint = try c.decodeIfPresent(String.self, forKey: .hostKeyFingerprint)
        mode = try c.decodeIfPresent(String.self, forKey: .mode)
        shell = try c.decodeIfPresent(String.self, forKey: .shell)
        herdrCommand = try c.decodeIfPresent(String.self, forKey: .herdrCommand)
        screenMode = try c.decodeIfPresent(String.self, forKey: .screenMode)
        screenHost = try c.decodeIfPresent(String.self, forKey: .screenHost)
        screenPort = try c.decodeIfPresent(UInt16.self, forKey: .screenPort)
        screenPath = try c.decodeIfPresent(String.self, forKey: .screenPath)
        screenDirectURL = try c.decodeIfPresent(String.self, forKey: .screenDirectURL)
        vncPassword = try c.decodeIfPresent(String.self, forKey: .vncPassword)
        companionPort = try c.decodeIfPresent(UInt16.self, forKey: .companionPort)
        companionToken = try c.decodeIfPresent(String.self, forKey: .companionToken)
    }

    struct ResolvedPairing: Equatable, Sendable {
        let profile: HostProfile
        let sshCredential: SSHCredential
        let vncPassword: String?
        let companionToken: String?
    }

    /// Parses a `pocketcrew://pair?data=...` URL, a `pocketcrew://pair?host=...` query URL,
    /// raw JSON, or base64/base64url encoded JSON.
    static func parse(_ rawInput: String) throws -> PairingPayload {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PairingPayloadError.emptyInput
        }

        if let url = URL(string: trimmed),
           url.scheme?.lowercased() == "pocketcrew" {
            return try parseURL(url)
        }

        if trimmed.hasPrefix("{") {
            return try decodeJSON(Data(trimmed.utf8))
        }

        // Accept base64 / base64url JSON string directly.
        if let decoded = decodeBase64URL(trimmed) {
            return try decodeJSON(decoded)
        }

        // Handle pasted multi-line text containing a pocketcrew:// link.
        if let range = trimmed.range(of: "pocketcrew://[^\\s]+", options: .regularExpression),
           let url = URL(string: String(trimmed[range])) {
            return try parseURL(url)
        }

        throw PairingPayloadError.invalidFormat
    }

    static func parseURL(_ url: URL) throws -> PairingPayload {
        guard url.scheme?.lowercased() == "pocketcrew",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw PairingPayloadError.invalidFormat
        }
        let items = components.queryItems ?? []
        let map = Dictionary(items.compactMap { item -> (String, String)? in
            guard let val = item.value else { return nil }
            return (item.name.lowercased(), val)
        }, uniquingKeysWith: { _, latest in latest })

        if let encoded = map["data"] ?? map["d"],
           let jsonData = decodeBase64URL(encoded) {
            return try decodeJSON(jsonData)
        }

        guard let host = map["host"], !host.isEmpty,
              let user = map["user"] ?? map["username"], !user.isEmpty else {
            throw PairingPayloadError.missingRequiredFields
        }

        let keyValue: String?
        if let rawKey = map["key"], !rawKey.isEmpty {
            if rawKey.contains("BEGIN OPENSSH PRIVATE KEY") {
                keyValue = rawKey
            } else if let decodedKeyData = decodeBase64URL(rawKey),
                      let decodedKey = String(data: decodedKeyData, encoding: .utf8) {
                keyValue = decodedKey
            } else {
                keyValue = rawKey
            }
        } else {
            keyValue = nil
        }

        return PairingPayload(
            version: map["v"].flatMap(Int.init) ?? 1,
            name: map["name"],
            host: host,
            port: map["port"].flatMap(UInt16.init),
            username: user,
            password: map["pw"] ?? map["password"],
            privateKey: keyValue,
            hostKeyFingerprint: map["fp"] ?? map["fingerprint"],
            mode: map["mode"],
            shell: map["shell"],
            herdrCommand: map["cmd"] ?? map["herdr"],
            screenMode: map["screen"],
            screenHost: map["shost"],
            screenPort: map["sport"].flatMap(UInt16.init),
            screenPath: map["spath"],
            screenDirectURL: map["surl"],
            vncPassword: map["vncpw"],
            companionPort: map["dport"].flatMap(UInt16.init),
            companionToken: map["dtoken"]
        )
    }

    func encodeDeepLink() throws -> String {
        let data = try JSONEncoder().encode(self)
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "pocketcrew://pair?data=\(b64)"
    }

    func resolve(existingProfileID: UUID? = nil, existingCredentialID: UUID? = nil) throws -> ResolvedPairing {
        guard version == 1 || version == 2 else {
            throw PairingPayloadError.unsupportedVersion(version)
        }
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPort = port ?? 22
        guard !cleanHost.isEmpty, !cleanUser.isEmpty, resolvedPort > 0 else {
            throw PairingPayloadError.missingRequiredFields
        }

        let sshCredential: SSHCredential
        if let key = privateKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            let normalizedKey: String
            if key.contains("BEGIN OPENSSH PRIVATE KEY") {
                normalizedKey = key
            } else if let decoded = Self.decodeBase64URL(key),
                      let pem = String(data: decoded, encoding: .utf8),
                      pem.contains("BEGIN OPENSSH PRIVATE KEY") {
                normalizedKey = pem
            } else {
                throw PairingPayloadError.invalidCredential
            }
            _ = try OpenSSHPrivateKeyParser.parse(normalizedKey)
            sshCredential = .privateKey(normalizedKey)
        } else if let pw = password, !pw.isEmpty {
            sshCredential = .password(pw)
        } else {
            throw PairingPayloadError.invalidCredential
        }

        let resolvedMode: HerdrIntegrationMode = {
            switch mode?.lowercased() {
            case "core", "herdr_core", "herdrcore", "hc": return .herdrCore
            default: return .herdrCLI
            }
        }()

        let resolvedShell: RemoteShellKind = {
            switch shell?.lowercased() {
            case "powershell", "pwsh", "windows", "win": return .powerShell
            default: return .posix
            }
        }()

        let resolvedScreenMode: RemoteScreenMode = {
            switch screenMode?.lowercased() {
            case "disabled", "off", "none": return .disabled
            case "direct", "https", "directurl": return .directURL
            default: return .sshTunnelNoVNC
            }
        }()

        let cleanVNCPW = vncPassword?.isEmpty == false ? vncPassword : nil
        let vncCredID: UUID? = (resolvedScreenMode != .disabled && cleanVNCPW != nil) ? UUID() : nil

        let screenConfig = RemoteScreenConfiguration(
            mode: resolvedScreenMode,
            remoteHost: (screenHost?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? screenHost!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "127.0.0.1",
            remotePort: screenPort ?? 6080,
            path: (screenPath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? screenPath!.trimmingCharacters(in: .whitespacesAndNewlines)
                : "/vnc.html",
            directURLString: screenDirectURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            passwordCredentialID: vncCredID
        )
        do {
            try screenConfig.validate()
        } catch {
            throw PairingPayloadError.invalidRemoteScreen
        }

        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFP = hostKeyFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trustedFP = (cleanFP?.hasPrefix("SHA256:") == true) ? cleanFP : nil

        let cleanCompanionToken = companionToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCompanion = (cleanCompanionToken?.isEmpty == false)
        let companionConfig = HostCompanionConfiguration(
            enabled: hasCompanion,
            remotePort: companionPort ?? 47821,
            tokenCredentialID: hasCompanion ? UUID() : nil
        )

        let profile = HostProfile(
            id: existingProfileID ?? UUID(),
            name: (cleanName?.isEmpty == false) ? cleanName! : cleanHost,
            hostname: cleanHost,
            port: resolvedPort,
            username: cleanUser,
            credentialID: existingCredentialID ?? UUID(),
            trustedHostKeyFingerprint: trustedFP,
            integrationMode: resolvedMode,
            remoteShell: resolvedShell,
            herdrCommand: herdrCommand,
            remoteScreen: screenConfig,
            companion: companionConfig
        )
        try profile.validate()

        return ResolvedPairing(
            profile: profile,
            sshCredential: sshCredential,
            vncPassword: cleanVNCPW,
            companionToken: hasCompanion ? cleanCompanionToken : nil
        )
    }

    private static func decodeJSON(_ data: Data) throws -> PairingPayload {
        do {
            return try JSONDecoder().decode(PairingPayload.self, from: data)
        } catch {
            throw PairingPayloadError.invalidFormat
        }
    }

    private static func decodeBase64URL(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }
}
