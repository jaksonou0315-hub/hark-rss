import SwiftUI

@main
struct CinematicPlayerApp: App {
    var body: some Scene {
        WindowGroup {
            PlayerScreen()
                .preferredColorScheme(.dark)
        }
    }
}
