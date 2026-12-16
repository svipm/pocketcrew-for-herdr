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
        }
    }
}
