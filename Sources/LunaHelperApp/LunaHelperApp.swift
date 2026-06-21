import SwiftUI

@main
struct Insta360HelperApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .navigationTitle("Insta360Helper")
        }
        .windowStyle(.titleBar)
        .windowResizability(.contentSize)
    }
}
