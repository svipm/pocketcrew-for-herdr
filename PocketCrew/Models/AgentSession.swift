import Foundation

enum AgentStatus: String, CaseIterable, Identifiable {
    case needsYou = "Needs you"
    case running = "Running"
    case completed = "Done"
    case idle = "Idle"

    var id: String { rawValue }
}

enum EntryKind {
    case agent
    case user
    case system
}

struct TimelineEntry: Identifiable {
    let id = UUID()
    let kind: EntryKind
    let text: String
    let date: Date
}

struct AgentSession: Identifiable {
    let id: UUID
    var title: String
    var repository: String
    var branch: String
    var agent: String
    var model: String
    var computer: String
    var status: AgentStatus
    var summary: String
    var updatedAt: Date
    var timeline: [TimelineEntry]
    var terminalText: String

    static func sampleData(now: Date = .now) -> [AgentSession] {
        [
            AgentSession(
                id: UUID(),
                title: "Checkout flow",
                repository: "storefront-ios",
                branch: "feat/checkout-refresh",
                agent: "Claude Code",
                model: "Claude Sonnet",
                computer: "Studio Mac",
                status: .needsYou,
                summary: "The migration is ready. Should I run it against the local database?",
                updatedAt: now.addingTimeInterval(-150),
                timeline: [
                    TimelineEntry(kind: .system, text: "Claude Code · storefront-ios · feat/checkout-refresh", date: now.addingTimeInterval(-1800)),
                    TimelineEntry(kind: .user, text: "Finish the checkout refresh and run the relevant tests. Tell me before changing the database.", date: now.addingTimeInterval(-1600)),
                    TimelineEntry(kind: .agent, text: "The checkout changes are in place and all 24 unit tests pass. I found a local database migration in the next step. Do you want me to run it?", date: now.addingTimeInterval(-150))
                ],
                terminalText: "✓ Updated CheckoutView.swift\n✓ Updated CheckoutViewModel.swift\n✓ Tests: 24 passed, 0 failed\n\nMigration available:\n  2026_12_add_saved_addresses.sql\n\nWaiting for your direction…"
            ),
            AgentSession(
                id: UUID(),
                title: "Session transport",
                repository: "pocketcrew",
                branch: "main",
                agent: "Codex",
                model: "GPT-5 Codex",
                computer: "Mac mini",
                status: .running,
                summary: "Mapping the SSH stream into a clean session timeline.",
                updatedAt: now.addingTimeInterval(-420),
                timeline: [
                    TimelineEntry(kind: .system, text: "Codex · pocketcrew · main", date: now.addingTimeInterval(-2500)),
                    TimelineEntry(kind: .user, text: "Sketch the direct SSH connection boundary and keep credentials in Keychain.", date: now.addingTimeInterval(-2200)),
                    TimelineEntry(kind: .agent, text: "I have the connection flow outlined. I am checking how to separate the SSH stream from the SwiftUI session model.", date: now.addingTimeInterval(-420))
                ],
                terminalText: "Inspecting connection adapter…\n\n› Reviewing host key verification\n› Checking session message framing\n\nAgent is working.\n"
            ),
            AgentSession(
                id: UUID(),
                title: "Docs cleanup",
                repository: "api-gateway",
                branch: "docs/auth-guide",
                agent: "Codex",
                model: "GPT-5 Codex",
                computer: "Studio Mac",
                status: .completed,
                summary: "Updated the auth guide and checked all linked examples.",
                updatedAt: now.addingTimeInterval(-3600),
                timeline: [
                    TimelineEntry(kind: .system, text: "Codex · api-gateway · docs/auth-guide", date: now.addingTimeInterval(-7000)),
                    TimelineEntry(kind: .user, text: "Refresh the authentication guide and check the examples.", date: now.addingTimeInterval(-6800)),
                    TimelineEntry(kind: .agent, text: "Done. The guide is updated, and every linked example resolves.", date: now.addingTimeInterval(-3600))
                ],
                terminalText: "✓ Updated docs/authentication.md\n✓ Checked 8 linked examples\n\nTask complete.\n"
            )
        ]
    }
}
