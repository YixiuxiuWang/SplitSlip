import Foundation
import SwiftData
import SwiftUI
#if DEBUG && targetEnvironment(simulator)
import ReceiptSplitterCore
#endif

// Choose the App before SwiftUI initializes any of the sample's stored properties.
@main
@MainActor
enum TrialAppEntry {
    static func main() {
        #if DEBUG && targetEnvironment(simulator)
        // A UI test launches the actual app, even under the offline test scheme.
        if FishUIFixture.current != nil {
            ReceiptSplitterApp.main()
            return
        }
        #endif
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
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = FishUIFixture.current {
            do {
                let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
                let container = try ModelContainer(for: PersonRecord.self, LedgerSnapshotRecord.self, configurations: config)
                let book = try fixture.makeLedger(container)
                let session = FishManualSession(directory: FishUIFixture.directory, configured: { nil })
                modelContainer = container
                ledger = book
                _fishSession = StateObject(wrappedValue: session)
                session.prepare(book)
                return
            } catch {
                fatalError("Could not prepare UI fixture: \(error)")
            }
        }
        #endif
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

#if DEBUG && targetEnvironment(simulator)
enum FishUIFixture: String, Sendable {
    case move, ledger, large, empty

    static let current: Self? = {
        guard let value = ProcessInfo.processInfo.environment["FISH_UI_FIXTURE"] else { return nil }
        guard let fixture = Self(rawValue: value) else { fatalError("Unknown FISH_UI_FIXTURE") }
        return fixture
    }()
    static let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private static let suite = "FishUIFixture." + UUID().uuidString
    static var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private struct Package: Encodable {
        let format = "xiaoyu.move"
        let version = 1
        let snapshot: LedgerSnapshot
    }

    @MainActor
    func makeLedger(_ container: ModelContainer) throws -> LedgerViewModel {
        let store = SwiftDataLedgerStateStore(modelContext: container.mainContext, migratingFrom: nil)
        let book = LedgerViewModel(storage: store, history: LedgerHistory())
        if self == .empty { return book }
        let snapshot = sample(base: book.currentSnapshot, count: self == .large ? 2000 : 106)
        if self == .large {
            // Keep the stress case independent of the cost of a 2,000-row import.
            store.saveSnapshot(snapshot)
            store.flush()
            let loaded = LedgerViewModel(storage: store)
            precondition(loaded.receipts.count == 2000)
            return loaded
        }
        let bytes = try JSONEncoder().encode(Package(snapshot: snapshot))
        if self == .move {
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            try bytes.write(to: MoveFile.drop, options: .atomic)
        } else {
            let plan = try MovePlan.make(MovePackage.read(bytes), into: book.currentSnapshot)
            let step = try book.commitMove(plan, defaults: Self.defaults)
            precondition(step != nil && book.receipts.count == 106)
        }
        return book
    }

    @MainActor
    func sample(base: LedgerSnapshot, count: Int) -> LedgerSnapshot {
        func id(_ index: Int) -> UUID {
            UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
        }
        var snapshot = base
        let latest = Date(timeIntervalSince1970: 1_798_632_000)
        let names = ["AK", "BL", "CM", "DN", "EJ", "FS", "GRT", "HW", "JAX", "KR"]
        snapshot.people = names.enumerated().map { index, name in
            Person(id: id(index + 1), name: name, themeColorHex: AppTheme.primaryHex,
                   isSelf: false, createdAt: latest.addingTimeInterval(-Double(count * 86400)))
        }
        snapshot.balanceBasis = Dictionary(uniqueKeysWithValues: snapshot.people.map { ($0.id, .zero) })
        let shops = ["REEF CAFE", "SUNRISE MARKET", "PINE BOOKS", "BAY BAKERY", "HARBOR DINER"]
        for index in 0..<count {
            let merchant: String
            switch index {
            case 0: merchant = "OCEAN MART"
            case 1: merchant = "NORTH PACIFIC INTERNATIONAL WHOLESALE MARKET AND GARDEN CENTER"
            case 2, 17, 32, 47, 62, 77, 92: merchant = ""
            default: merchant = shops[index % shops.count]
            }
            let day = latest.addingTimeInterval(-Double(index * 86400))
            let total = index == 0 ? 4_275 : (index == 1 ? 123_456_789 : 500 + index * 13)
            let me = base.selfPerson.id
            let friend = index < names.count ? snapshot.people[index].id : nil
            let payer = index.isMultiple(of: 2) ? me : (friend ?? me)
            let receipt = Receipt(id: id(100 + index), merchantName: merchant, date: day, currency: .usd,
                                  payerPersonId: payer, source: .manual, rawTotalMinor: total, taxMinor: 0,
                                  tipMinor: 0, discountMinor: 0, rawOCRLayout: nil, createdAt: day, updatedAt: day,
                                  category: index.isMultiple(of: 2) ? .groceries : nil)
            let item = ReceiptItem(id: id(3100 + index), receiptId: receipt.id, name: "APPLE",
                                   quantity: 1, amountMinor: total, sourceLineReference: nil)
            snapshot.receipts.append(receipt)
            snapshot.receiptItems.append(item)
            let other = index == 0 ? 1_275 : (friend == nil ? 0 : total / 3)
            snapshot.itemShares.append(ItemShare(id: id(6100 + index), receiptItemId: item.id, personId: me,
                                                 amountMinor: total - other, isManualOverride: friend != nil))
            if let friend {
                snapshot.itemShares.append(ItemShare(id: id(9100 + index), receiptItemId: item.id, personId: friend,
                                                     amountMinor: other, isManualOverride: true))
            }
        }
        return snapshot
    }
}
#endif
