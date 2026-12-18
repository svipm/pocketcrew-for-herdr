import Combine
import Foundation

enum ConnectionState: Equatable {
    case disconnected
    case connecting(hostName: String)
    case connected(hostName: String, serverName: String, serverVersion: String)
    case failed(hostName: String, message: String)

    var isLive: Bool {
        if case .connected = self { return true }
        return false
    }
}

struct PendingHostKeyApproval: Identifiable, Equatable {
    let id = UUID()
    let profile: HostProfile
    let fingerprint: String
}

struct PendingForceSend: Identifiable, Equatable {
    let id = UUID()
    let sessionID: UUID
    let sessionTitle: String
    let message: String
    let reason: String
}

enum LaunchAgentOutcome: Equatable {
    case launched(sessionID: UUID?)
    case failed(String)
}

@MainActor
final class InboxStore: ObservableObject {
    @Published internal(set) var sessions: [AgentSession] = []
    @Published internal(set) var workspaces: [HerdrCLIWorkspace] = []
    @Published internal(set) var savedProfiles: [HostProfile] = []
    @Published internal(set) var activeProfile: HostProfile?
    @Published internal(set) var connectionState: ConnectionState = .disconnected
    @Published internal(set) var isRefreshing = false
    @Published internal(set) var isLaunchingAgent = false
    @Published internal(set) var isReconnecting = false
    @Published internal(set) var isCheckingDiagnostics = false
    @Published internal(set) var isRealtimeConnected = false
    @Published internal(set) var diagnostics: HostDiagnosticsReport?
    @Published internal(set) var lastRefreshError: String?
    @Published internal(set) var lastSyncedAt: Date?
    @Published var pendingHostKeyApproval: PendingHostKeyApproval?
    @Published var pendingForceSend: PendingForceSend?
    @Published var activeRemoteScreen: RemoteScreenSession?
    @Published var toast: ToastMessage?
    @Published var notice: String?

    let profileStore: HostProfileStore
    let credentialStore: KeychainCredentialStore

    let fallbackConnection: any AgentConnection
    var liveConnection: (any LiveAgentConnection)?
    var didAttemptInitialAutoConnect = false
    var subscribedSessionID: UUID?
    var connectionGeneration: UInt64 = 0
    var diagnosticsTask: Task<Void, Never>?
    var realtimeSubscriptionTask: Task<Void, Never>?
    var refreshRequestID: UUID?
    var reconnectRequestID: UUID?

    init(
        connection: (any AgentConnection)? = nil,
        profileStore: HostProfileStore = HostProfileStore(),
        credentialStore: KeychainCredentialStore = KeychainCredentialStore()
    ) {
        self.fallbackConnection = connection ?? DisconnectedAgentConnection()
        self.profileStore = profileStore
        self.credentialStore = credentialStore
    }

    var activeConnection: any AgentConnection {
        if let liveConnection { return liveConnection }
        return fallbackConnection
    }

    var connectionName: String {
        activeConnection.displayName
    }

    var isLive: Bool {
        liveConnection != nil
    }

    var supportsInteractiveKeys: Bool {
        liveConnection?.supportsInteractiveKeys ?? false
    }

    var supportsFocusAgent: Bool {
        liveConnection?.supportsFocusAgent ?? false
    }

    var supportsAgentManagement: Bool {
        liveConnection?.supportsAgentManagement ?? false
    }

    var supportsCloseAgent: Bool {
        liveConnection?.supportsCloseAgent ?? false
    }

    var supportsHostCompanion: Bool {
        liveConnection?.supportsHostCompanion ?? false
    }

    var activeBackendTitle: String {
        guard let liveConnection else { return "未连接" }
        if liveConnection.supportsHostCompanion {
            return "实时伴侣"
        }
        switch liveConnection.profile.integrationMode {
        case .herdrCLI: return "Herdr CLI"
        case .herdrCore: return "Herdr Core"
        }
    }

    func showToast(_ title: String, detail: String? = nil, style: ToastMessage.Style = .info) {
        toast = ToastMessage(style: style, title: title, detail: detail)
        switch style {
        case .success: PocketHaptics.notify(.success)
        case .warning: PocketHaptics.notify(.warning)
        case .error: PocketHaptics.notify(.error)
        case .info: PocketHaptics.impact(.light)
        }
    }

    var canOpenRemoteScreen: Bool {
        if let activeProfile, activeProfile.remoteScreen.isEnabled {
            switch activeProfile.remoteScreen.mode {
            case .disabled:
                return false
            case .sshTunnelNoVNC:
                return liveConnection != nil
            case .directURL:
                return true
            }
        }
        return false
    }

    func session(id: UUID) -> AgentSession? {
        sessions.first { $0.id == id }
    }

    static func isCurrentGeneration(_ requestGeneration: UInt64, currentGeneration: UInt64) -> Bool {
        requestGeneration == currentGeneration
    }
}
