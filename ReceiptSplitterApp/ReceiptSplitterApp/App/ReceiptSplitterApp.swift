import SwiftData
import SwiftUI

@main
struct ReceiptSplitterApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(for: [
            PersonRecord.self
        ])
    }
}
