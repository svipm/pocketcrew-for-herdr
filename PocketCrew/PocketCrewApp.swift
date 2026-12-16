import SwiftUI

@main
struct PocketCrewApp: App {
    @StateObject private var inbox = InboxStore()

    var body: some Scene {
        WindowGroup {
            InboxView()
                .environmentObject(inbox)
                .tint(PocketPalette.accent)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .onOpenURL { url in
                    guard url.scheme?.lowercased() == "pocketcrew" else { return }
                    Task { await inbox.pairAndConnect(from: url.absoluteString) }
                }
        }
    }
}
