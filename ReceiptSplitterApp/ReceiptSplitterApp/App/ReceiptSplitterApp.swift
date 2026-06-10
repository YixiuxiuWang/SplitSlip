import SwiftData
import SwiftUI

@main
struct ReceiptSplitterApp: App {
    private let modelContainer: ModelContainer

    init() {
        self.modelContainer = Self.makeModelContainer()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(
                ledgerStateStore: SwiftDataLedgerStateStore(modelContext: modelContainer.mainContext)
            )
        }
        .modelContainer(modelContainer)
    }

    private static func makeModelContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: PersonRecord.self, LedgerSnapshotRecord.self)
        } catch {
            fatalError("Failed to create SwiftData model container: \(error)")
        }
    }
}
