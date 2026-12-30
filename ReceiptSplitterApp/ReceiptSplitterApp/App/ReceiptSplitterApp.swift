import Foundation
import SwiftData
import SwiftUI

// Choose the App before SwiftUI initializes any of the sample's stored properties.
@main
@MainActor
enum TrialAppEntry {
    static func main() {
        #if LEDGER_TRIAL_OFFLINE
        launch(environment: ProcessInfo.processInfo.environment,
               blank: { BlankTrialHost.main() },
               sample: { ReceiptSplitterApp.main() })
        #else
        ReceiptSplitterApp.main()
        #endif
    }

    static func launch(environment: [String: String], blank: () -> Void, sample: () -> Void) {
        // A direct test run may omit the shared scheme's TestAction environment.
        if environment["LEDGER_TRIAL_TEST_HOST"] == "1" ||
            environment["XCTestConfigurationFilePath"] != nil ||
            environment["XCTestBundlePath"] != nil ||
            environment["XCTestSessionIdentifier"] != nil {
            blank()
        } else {
            sample()
        }
    }
}

@MainActor
struct BlankTrialHost: App {
    private(set) static var didLaunch = false

    init() { Self.didLaunch = true }

    var body: some Scene {
        WindowGroup { EmptyView() }
    }
}

@MainActor
struct ReceiptSplitterApp: App {
    // 在场景上读取系统外观。水面只为宿主请求白色状态栏，正文仍跟随系统。
    @Environment(\.colorScheme) private var systemScheme
    @StateObject private var fishSession: FishManualSession
    private let ledger: LedgerViewModel
    private let modelContainer: ModelContainer

    init() {
        let container = Self.makeModelContainer()
        let session = FishManualSession()
        modelContainer = container
        ledger = LedgerViewModel(storage: SwiftDataLedgerStateStore(modelContext: container.mainContext), history: .local())
        _fishSession = StateObject(wrappedValue: session)
        session.prepare(ledger)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(ledger: ledger)
            .environmentObject(fishSession)
            .environment(\.colorScheme, systemScheme)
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
