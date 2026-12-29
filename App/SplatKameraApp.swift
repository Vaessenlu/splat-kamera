import SwiftUI

@main struct SplatKameraApp: App {
    @State private var store = ProjectStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if let screen = Demo.screen { DemoView(screen: screen) } else { ProjectListView() }
            }
            .environment(store)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
        }
    }
}
