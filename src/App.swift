import SwiftUI

@main
struct QuireIOSApp: App {
    @StateObject private var session = QuireSession()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            QuireRoot(session: session)
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        session.setForeground(true)
                    } else if phase == .background {
                        session.setForeground(false)
                    }
                }
        }
    }
}
