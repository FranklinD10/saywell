import SwiftUI

@main
struct SaywellApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-keyboardDemo") {
                    KeyboardDemo()
                } else {
                    RootView(model: AppModel.shared)
                }
            #else
                RootView(model: AppModel.shared)
            #endif
        }
    }
}
