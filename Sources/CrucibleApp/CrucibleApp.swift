import CrucibleUI
import SwiftUI

@main
struct CrucibleApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { ProjectDocument() }) { file in
            MainWindow(store: file.document.store)
        }
        .defaultSize(width: 1360, height: 840)
        .commands { ViewCommands() }
        Window("Езда", id: "ride") { RideView() }
            .defaultSize(width: 1000, height: 760)
        Settings {
            TabView {
                AssistantSettings().tabItem { Label("Помощник", systemImage: "bubble.left.and.text.bubble.right") }
                WorldSettings().tabItem { Label("Мир", systemImage: "globe.europe.africa") }
            }
            .frame(width: 560)
        }
    }
}
