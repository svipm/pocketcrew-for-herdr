import Combine
import Foundation

@MainActor
final class InboxStore: ObservableObject {
    @Published private(set) var sessions = AgentSession.sampleData()
    @Published var notice: String?

    private let connection: any AgentConnection

    init(connection: (any AgentConnection)? = nil) {
        self.connection = connection ?? DemoAgentConnection()
    }

    var connectionName: String { connection.displayName }

    func session(id: UUID) -> AgentSession? {
        sessions.first { $0.id == id }
    }

    func send(_ text: String, to id: UUID) async {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        sessions[index].timeline.append(TimelineEntry(kind: .user, text: trimmed, date: .now))
        sessions[index].updatedAt = .now

        do {
            try await connection.send(trimmed, to: sessions[index])
            if connection.isLive {
                notice = "Message sent to \(sessions[index].computer)."
            } else {
                notice = "Preview only — this message stayed on this device."
            }
        } catch {
            notice = "Could not send message: \(error.localizedDescription)"
        }
    }

    func dismissNotice() {
        notice = nil
    }
}
