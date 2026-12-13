import SwiftUI

@main
struct EffectorApp: App {
    var body: some Scene {
        WindowGroup {
            GalleryView()
                .preferredColorScheme(.dark)
                .tint(.white)
                .task { await EngineService.shared.start() }
        }
    }
}
