import SwiftUI

@main
struct OpticalFileTransferApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
#if os(macOS)
        .defaultSize(width: 840, height: 760)
#endif
    }
}
