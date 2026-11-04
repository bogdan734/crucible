import CrucibleUI
import SwiftUI

@main
struct CrucibleApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { MainActor.assumeIsolated { ProjectDocument() } }) { file in
            MainWindow(store: file.document.store)
        }
    }
}
