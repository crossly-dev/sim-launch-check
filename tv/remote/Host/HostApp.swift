import SwiftUI

// The UI test bundle needs an app target to belong to. It is never launched.
@main
struct HostApp: App {
    var body: some Scene {
        WindowGroup {
            Text("remote host")
        }
    }
}
