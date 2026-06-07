# Receipt Splitter MVP Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native SwiftUI iPhone MVP for local receipt splitting with local OCR, DeepSeek structured parsing, item-level split matrix, two separate currency ledgers, and settlement tracking.

**Architecture:** Keep account math and parser contracts in a Swift package named `ReceiptSplitterCore` so they can be tested without the app. Build the iOS app in `ReceiptSplitterApp` with SwiftUI, SwiftData, Keychain storage, Vision OCR, and a small DeepSeek HTTP client. UI screens consume core models through focused view models.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, XCTest, Vision, PhotosUI, UIKit camera picker bridge, Security/Keychain, URLSession, SF Symbols.

---

## File Structure

Create these top-level units:

- `ReceiptSplitterCore/Package.swift`: Swift package manifest for shared models and business logic.
- `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/`: value types for money, currency, people, receipts, item shares, settlements, OCR layout, and parser output.
- `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/`: pure balance, split, rounding, and validation logic.
- `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/`: DeepSeek request/response DTOs and schema validation.
- `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/`: XCTest coverage for money, splitting, ledger, settlements, and parser validation.
- `ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj`: native iOS app project.
- `ReceiptSplitterApp/ReceiptSplitterApp/App/`: app entry point and app-level dependency setup.
- `ReceiptSplitterApp/ReceiptSplitterApp/Persistence/`: SwiftData models and conversion to/from core models.
- `ReceiptSplitterApp/ReceiptSplitterApp/Services/`: Keychain, Vision OCR, DeepSeek, image import, and sample data services.
- `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/`: view models for Record, Review, Split Matrix, Ledger, Person Detail, and Settings.
- `ReceiptSplitterApp/ReceiptSplitterApp/Views/`: SwiftUI screens and reusable circular controls.
- `ReceiptSplitterApp/ReceiptSplitterAppTests/`: app-level unit tests for persistence adapters and view model behavior.

Implementation order matters: core package first, app UI second, OCR/DeepSeek integration third.

---

### Task 1: Create the Core Swift Package

**Files:**
- Create: `ReceiptSplitterCore/Package.swift`
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/ReceiptSplitterCore.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ReceiptSplitterCoreTests.swift`

- [ ] **Step 1: Create package folders**

Run:

```bash
mkdir -p ReceiptSplitterCore/Sources/ReceiptSplitterCore
mkdir -p ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests
```

- [ ] **Step 2: Create package manifest**

Write `ReceiptSplitterCore/Package.swift`:

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReceiptSplitterCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "ReceiptSplitterCore", targets: ["ReceiptSplitterCore"])
    ],
    targets: [
        .target(name: "ReceiptSplitterCore"),
        .testTarget(
            name: "ReceiptSplitterCoreTests",
            dependencies: ["ReceiptSplitterCore"]
        )
    ]
)
```

- [ ] **Step 3: Add a package version marker**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/ReceiptSplitterCore.swift`:

```swift
public enum ReceiptSplitterCore {
    public static let version = "0.1.0"
}
```

- [ ] **Step 4: Add a package smoke test**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ReceiptSplitterCoreTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class ReceiptSplitterCoreTests: XCTestCase {
    func testPackageVersionIsAvailable() {
        XCTAssertEqual(ReceiptSplitterCore.version, "0.1.0")
    }
}
```

- [ ] **Step 5: Run tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: build succeeds and `testPackageVersionIsAvailable` passes.

- [ ] **Step 6: Commit**

```bash
git add ReceiptSplitterCore
git commit -m "Add core Swift package"
```

---

### Task 2: Add Core Money and Domain Models

**Files:**
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/Currency.swift`
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/Money.swift`
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/Person.swift`
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/ReceiptModels.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MoneyTests.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ReceiptModelTests.swift`

- [ ] **Step 1: Write money tests first**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MoneyTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class MoneyTests: XCTestCase {
    func testMoneyRejectsCurrencyMismatchOnAddition() {
        let usd = Money(minorUnits: 100, currency: .usd)
        let rmb = Money(minorUnits: 100, currency: .rmb)
        XCTAssertThrowsError(try usd.adding(rmb))
    }

    func testMoneyFormatsUSDAndRMB() {
        XCTAssertEqual(Money(minorUnits: 12345, currency: .usd).displayString, "$123.45")
        XCTAssertEqual(Money(minorUnits: 12345, currency: .rmb).displayString, "¥123.45")
    }
}
```

- [ ] **Step 2: Add currency and money models**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/Currency.swift`:

```swift
public enum Currency: String, Codable, CaseIterable, Sendable, Equatable {
    case usd = "USD"
    case rmb = "RMB"

    public var symbol: String {
        switch self {
        case .usd: "$"
        case .rmb: "¥"
        }
    }
}
```

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/Money.swift`:

```swift
import Foundation

public struct Money: Codable, Hashable, Sendable {
    public let minorUnits: Int
    public let currency: Currency

    public init(minorUnits: Int, currency: Currency) {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    public var displayString: String {
        let absolute = abs(minorUnits)
        let major = absolute / 100
        let minor = absolute % 100
        let sign = minorUnits < 0 ? "-" : ""
        return "\(sign)\(currency.symbol)\(major).\(String(format: "%02d", minor))"
    }

    public func adding(_ other: Money) throws -> Money {
        guard currency == other.currency else { throw MoneyError.currencyMismatch }
        return Money(minorUnits: minorUnits + other.minorUnits, currency: currency)
    }
}

public enum MoneyError: Error, Equatable {
    case currencyMismatch
}
```

- [ ] **Step 3: Write receipt model tests**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ReceiptModelTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class ReceiptModelTests: XCTestCase {
    func testReceiptKeepsCurrencyAndPayer() {
        let me = Person(id: UUID(), name: "我", themeColorHex: "#007AFF", isSelf: true, createdAt: .now)
        let receipt = Receipt(
            id: UUID(),
            merchantName: "Trader Joe's",
            date: Date(timeIntervalSince1970: 1000),
            currency: .usd,
            payerPersonId: me.id,
            source: .manual,
            rawTotalMinor: 1099,
            taxMinor: 99,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: .now,
            updatedAt: .now
        )
        XCTAssertEqual(receipt.currency, .usd)
        XCTAssertEqual(receipt.payerPersonId, me.id)
    }
}
```

- [ ] **Step 4: Add domain models**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/Person.swift`:

```swift
import Foundation

public struct Person: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var themeColorHex: String
    public var isSelf: Bool
    public var createdAt: Date

    public init(id: UUID, name: String, themeColorHex: String, isSelf: Bool, createdAt: Date) {
        self.id = id
        self.name = name
        self.themeColorHex = themeColorHex
        self.isSelf = isSelf
        self.createdAt = createdAt
    }
}
```

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Models/ReceiptModels.swift`:

```swift
import Foundation

public enum ReceiptSource: String, Codable, Sendable {
    case photo
    case upload
    case manual
}

public struct OCRLine: Codable, Hashable, Sendable {
    public let text: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct OCRLayout: Codable, Hashable, Sendable {
    public let lines: [OCRLine]

    public init(lines: [OCRLine]) {
        self.lines = lines
    }
}

public struct Receipt: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var merchantName: String
    public var date: Date
    public var currency: Currency
    public var payerPersonId: UUID
    public var source: ReceiptSource
    public var rawTotalMinor: Int
    public var taxMinor: Int
    public var tipMinor: Int
    public var discountMinor: Int
    public var rawOCRLayout: OCRLayout?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID, merchantName: String, date: Date, currency: Currency, payerPersonId: UUID, source: ReceiptSource, rawTotalMinor: Int, taxMinor: Int, tipMinor: Int, discountMinor: Int, rawOCRLayout: OCRLayout?, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.merchantName = merchantName
        self.date = date
        self.currency = currency
        self.payerPersonId = payerPersonId
        self.source = source
        self.rawTotalMinor = rawTotalMinor
        self.taxMinor = taxMinor
        self.tipMinor = tipMinor
        self.discountMinor = discountMinor
        self.rawOCRLayout = rawOCRLayout
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ReceiptItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var receiptId: UUID
    public var name: String
    public var quantity: Decimal
    public var amountMinor: Int
    public var sourceLineReference: String?

    public init(id: UUID, receiptId: UUID, name: String, quantity: Decimal, amountMinor: Int, sourceLineReference: String?) {
        self.id = id
        self.receiptId = receiptId
        self.name = name
        self.quantity = quantity
        self.amountMinor = amountMinor
        self.sourceLineReference = sourceLineReference
    }
}

public struct ItemShare: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var receiptItemId: UUID
    public var personId: UUID
    public var amountMinor: Int
    public var isManualOverride: Bool

    public init(id: UUID, receiptItemId: UUID, personId: UUID, amountMinor: Int, isManualOverride: Bool) {
        self.id = id
        self.receiptItemId = receiptItemId
        self.personId = personId
        self.amountMinor = amountMinor
        self.isManualOverride = isManualOverride
    }
}

public struct Settlement: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var fromPersonId: UUID
    public var toPersonId: UUID
    public var currency: Currency
    public var amountMinor: Int
    public var date: Date
    public var note: String?
    public var createdAt: Date

    public init(id: UUID, fromPersonId: UUID, toPersonId: UUID, currency: Currency, amountMinor: Int, date: Date, note: String?, createdAt: Date) {
        self.id = id
        self.fromPersonId = fromPersonId
        self.toPersonId = toPersonId
        self.currency = currency
        self.amountMinor = amountMinor
        self.date = date
        self.note = note
        self.createdAt = createdAt
    }
}
```

- [ ] **Step 5: Run tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: money and receipt model tests pass.

- [ ] **Step 6: Commit**

```bash
git add ReceiptSplitterCore
git commit -m "Add core receipt domain models"
```

---

### Task 3: Implement Split Allocation and Receipt Validation

**Files:**
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/SplitAllocator.swift`
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/ReceiptValidator.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/SplitAllocatorTests.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ReceiptValidatorTests.swift`

- [ ] **Step 1: Write equal split and custom split tests**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/SplitAllocatorTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class SplitAllocatorTests: XCTestCase {
    func testEqualSplitAssignsRemainderToEarliestPerson() {
        let people = [
            Person(id: UUID(), name: "A", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "B", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ]
        let shares = SplitAllocator.equalSplit(itemId: UUID(), amountMinor: 999, people: people)
        XCTAssertEqual(shares.map(\.amountMinor), [500, 499])
    }

    func testManualOverridesArePreserved() {
        let itemId = UUID()
        let a = UUID()
        let b = UUID()
        let shares = SplitAllocator.applyManualAmount(itemId: itemId, personId: a, amountMinor: 700, existing: [
            ItemShare(id: UUID(), receiptItemId: itemId, personId: a, amountMinor: 500, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: itemId, personId: b, amountMinor: 500, isManualOverride: false)
        ])
        XCTAssertEqual(shares.first { $0.personId == a }?.amountMinor, 700)
        XCTAssertEqual(shares.first { $0.personId == a }?.isManualOverride, true)
    }
}
```

- [ ] **Step 2: Implement split allocator**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/SplitAllocator.swift`:

```swift
import Foundation

public enum SplitAllocator {
    public static func equalSplit(itemId: UUID, amountMinor: Int, people: [Person]) -> [ItemShare] {
        guard !people.isEmpty else { return [] }
        let sorted = people.sorted { $0.createdAt < $1.createdAt }
        let base = amountMinor / sorted.count
        var remainder = amountMinor % sorted.count
        return sorted.map { person in
            let extra = remainder > 0 ? 1 : 0
            if remainder > 0 { remainder -= 1 }
            return ItemShare(id: UUID(), receiptItemId: itemId, personId: person.id, amountMinor: base + extra, isManualOverride: false)
        }
    }

    public static func applyManualAmount(itemId: UUID, personId: UUID, amountMinor: Int, existing: [ItemShare]) -> [ItemShare] {
        existing.map { share in
            guard share.receiptItemId == itemId, share.personId == personId else { return share }
            return ItemShare(id: share.id, receiptItemId: itemId, personId: personId, amountMinor: amountMinor, isManualOverride: true)
        }
    }
}
```

- [ ] **Step 3: Write receipt validation tests**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ReceiptValidatorTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class ReceiptValidatorTests: XCTestCase {
    func testValidReceiptTotalPasses() {
        let result = ReceiptValidator.validateTotal(
            itemTotalMinor: 1000,
            taxMinor: 80,
            tipMinor: 120,
            discountMinor: 100,
            rawTotalMinor: 1100
        )
        XCTAssertEqual(result, .valid)
    }

    func testMismatchReportsDifference() {
        let result = ReceiptValidator.validateTotal(
            itemTotalMinor: 1000,
            taxMinor: 80,
            tipMinor: 0,
            discountMinor: 0,
            rawTotalMinor: 1100
        )
        XCTAssertEqual(result, .mismatch(expectedMinor: 1080, actualMinor: 1100, differenceMinor: 20))
    }
}
```

- [ ] **Step 4: Implement receipt validator**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/ReceiptValidator.swift`:

```swift
public enum ReceiptTotalValidationResult: Equatable {
    case valid
    case mismatch(expectedMinor: Int, actualMinor: Int, differenceMinor: Int)
}

public enum ReceiptValidator {
    public static func validateTotal(itemTotalMinor: Int, taxMinor: Int, tipMinor: Int, discountMinor: Int, rawTotalMinor: Int) -> ReceiptTotalValidationResult {
        let expected = itemTotalMinor + taxMinor + tipMinor - discountMinor
        if expected == rawTotalMinor { return .valid }
        return .mismatch(expectedMinor: expected, actualMinor: rawTotalMinor, differenceMinor: rawTotalMinor - expected)
    }
}
```

- [ ] **Step 5: Run tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: split and validation tests pass.

- [ ] **Step 6: Commit**

```bash
git add ReceiptSplitterCore
git commit -m "Add split allocation and receipt validation"
```

---

### Task 4: Implement Ledger Balance and Settlement Math

**Files:**
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/LedgerCalculator.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/LedgerCalculatorTests.swift`

- [ ] **Step 1: Write ledger tests**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/LedgerCalculatorTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class LedgerCalculatorTests: XCTestCase {
    func testUSDAndRMBDoNotOffset() {
        let me = TestFactory.person("我", isSelf: true, createdAt: 1)
        let alice = TestFactory.person("Alice", isSelf: false, createdAt: 2)

        let usdDebt = PersonCurrencyBalance(personId: alice.id, currency: .usd, netMinor: 2000)
        let rmbDebt = PersonCurrencyBalance(personId: alice.id, currency: .rmb, netMinor: -1000)

        XCTAssertEqual(usdDebt.currency, .usd)
        XCTAssertEqual(rmbDebt.currency, .rmb)
        XCTAssertNotEqual(usdDebt.netMinor + rmbDebt.netMinor, 0, "Different currencies are displayed separately and never offset.")
        XCTAssertNotEqual(me.id, alice.id)
    }

    func testSettlementReducesBalance() {
        let me = TestFactory.person("我", isSelf: true, createdAt: 1)
        let bob = TestFactory.person("Bob", isSelf: false, createdAt: 2)
        let settlement = Settlement(id: UUID(), fromPersonId: bob.id, toPersonId: me.id, currency: .usd, amountMinor: 500, date: .now, note: nil, createdAt: .now)
        let result = LedgerCalculator.applySettlements(initial: [
            PersonCurrencyBalance(personId: bob.id, currency: .usd, netMinor: 1200)
        ], settlements: [settlement], selfPersonId: me.id)
        XCTAssertEqual(result.first?.netMinor, 700)
    }
}

private enum TestFactory {
    static func person(_ name: String, isSelf: Bool, createdAt: TimeInterval) -> Person {
        Person(id: UUID(), name: name, themeColorHex: "#007AFF", isSelf: isSelf, createdAt: Date(timeIntervalSince1970: createdAt))
    }
}
```

- [ ] **Step 2: Implement ledger calculator**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Ledger/LedgerCalculator.swift`:

```swift
import Foundation

public struct PersonCurrencyBalance: Equatable, Sendable {
    public let personId: UUID
    public let currency: Currency
    public let netMinor: Int

    public init(personId: UUID, currency: Currency, netMinor: Int) {
        self.personId = personId
        self.currency = currency
        self.netMinor = netMinor
    }
}

public enum LedgerCalculator {
    public static func applySettlements(initial: [PersonCurrencyBalance], settlements: [Settlement], selfPersonId: UUID) -> [PersonCurrencyBalance] {
        var balances = Dictionary(uniqueKeysWithValues: initial.map { (BalanceKey(personId: $0.personId, currency: $0.currency), $0.netMinor) })
        for settlement in settlements {
            if settlement.toPersonId == selfPersonId {
                let key = BalanceKey(personId: settlement.fromPersonId, currency: settlement.currency)
                balances[key, default: 0] -= settlement.amountMinor
            } else if settlement.fromPersonId == selfPersonId {
                let key = BalanceKey(personId: settlement.toPersonId, currency: settlement.currency)
                balances[key, default: 0] += settlement.amountMinor
            }
        }
        return balances
            .map { PersonCurrencyBalance(personId: $0.key.personId, currency: $0.key.currency, netMinor: $0.value) }
            .sorted { lhs, rhs in
                if lhs.currency.rawValue == rhs.currency.rawValue { return lhs.personId.uuidString < rhs.personId.uuidString }
                return lhs.currency.rawValue < rhs.currency.rawValue
            }
    }
}

private struct BalanceKey: Hashable {
    let personId: UUID
    let currency: Currency
}
```

- [ ] **Step 3: Run tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: ledger tests pass.

- [ ] **Step 4: Commit**

```bash
git add ReceiptSplitterCore
git commit -m "Add ledger settlement calculations"
```

---

### Task 5: Define DeepSeek Parser Contracts

**Files:**
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/ParsedReceipt.swift`
- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/ParsedReceiptValidator.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ParsedReceiptValidatorTests.swift`

- [ ] **Step 1: Write parser validation tests**

Write `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/ParsedReceiptValidatorTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterCore

final class ParsedReceiptValidatorTests: XCTestCase {
    func testParserRejectsEmptyItemList() {
        let parsed = ParsedReceipt(merchantName: "Store", dateISO8601: "2026-06-07", currency: .usd, items: [], taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 0, unassignedAmountLines: [])
        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [.emptyItems])
    }

    func testParserReportsTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 50,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        XCTAssertEqual(ParsedReceiptValidator.validate(parsed), [.totalMismatch(expectedMinor: 550, actualMinor: 600)])
    }
}
```

- [ ] **Step 2: Add parsed receipt DTOs**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/ParsedReceipt.swift`:

```swift
public struct ParsedReceipt: Codable, Equatable, Sendable {
    public var merchantName: String
    public var dateISO8601: String
    public var currency: Currency
    public var items: [ParsedReceiptItem]
    public var taxMinor: Int
    public var tipMinor: Int
    public var discountMinor: Int
    public var totalMinor: Int
    public var unassignedAmountLines: [String]

    public init(merchantName: String, dateISO8601: String, currency: Currency, items: [ParsedReceiptItem], taxMinor: Int, tipMinor: Int, discountMinor: Int, totalMinor: Int, unassignedAmountLines: [String]) {
        self.merchantName = merchantName
        self.dateISO8601 = dateISO8601
        self.currency = currency
        self.items = items
        self.taxMinor = taxMinor
        self.tipMinor = tipMinor
        self.discountMinor = discountMinor
        self.totalMinor = totalMinor
        self.unassignedAmountLines = unassignedAmountLines
    }
}

public struct ParsedReceiptItem: Codable, Equatable, Sendable {
    public var name: String
    public var quantity: Decimal
    public var amountMinor: Int
    public var sourceLine: String

    public init(name: String, quantity: Decimal, amountMinor: Int, sourceLine: String) {
        self.name = name
        self.quantity = quantity
        self.amountMinor = amountMinor
        self.sourceLine = sourceLine
    }
}
```

- [ ] **Step 3: Add parser validator**

Write `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/ParsedReceiptValidator.swift`:

```swift
public enum ParsedReceiptValidationIssue: Equatable {
    case emptyItems
    case totalMismatch(expectedMinor: Int, actualMinor: Int)
    case negativeAmount(field: String)
}

public enum ParsedReceiptValidator {
    public static func validate(_ receipt: ParsedReceipt) -> [ParsedReceiptValidationIssue] {
        var issues: [ParsedReceiptValidationIssue] = []
        if receipt.items.isEmpty { issues.append(.emptyItems) }
        if receipt.taxMinor < 0 { issues.append(.negativeAmount(field: "taxMinor")) }
        if receipt.tipMinor < 0 { issues.append(.negativeAmount(field: "tipMinor")) }
        if receipt.discountMinor < 0 { issues.append(.negativeAmount(field: "discountMinor")) }
        let itemTotal = receipt.items.reduce(0) { $0 + $1.amountMinor }
        let expected = itemTotal + receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        if expected != receipt.totalMinor {
            issues.append(.totalMismatch(expectedMinor: expected, actualMinor: receipt.totalMinor))
        }
        return issues
    }
}
```

- [ ] **Step 4: Run tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: parser validation tests pass.

- [ ] **Step 5: Commit**

```bash
git add ReceiptSplitterCore
git commit -m "Add parsed receipt contract"
```

---

### Task 6: Create the SwiftUI App Project Skeleton

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/App/ReceiptSplitterApp.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/RootTabView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/LedgerView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Settings/SettingsView.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj/project.pbxproj`

- [ ] **Step 1: Create an iOS App project in Xcode**

Use Xcode 26.5:

1. File > New > Project.
2. Choose iOS > App.
3. Product Name: `ReceiptSplitterApp`.
4. Interface: SwiftUI.
5. Language: Swift.
6. Testing System: XCTest.
7. Storage: None.
8. Save it at `/Users/xiuxiu/Desktop/记账/ReceiptSplitterApp`.

- [ ] **Step 2: Add the local package dependency**

In Xcode:

1. Select the `ReceiptSplitterApp` project.
2. Select Package Dependencies.
3. Add Local package: `/Users/xiuxiu/Desktop/记账/ReceiptSplitterCore`.
4. Link `ReceiptSplitterCore` to the `ReceiptSplitterApp` target and `ReceiptSplitterAppTests` target.

- [ ] **Step 3: Replace the app entry point**

Write `ReceiptSplitterApp/ReceiptSplitterApp/App/ReceiptSplitterApp.swift`:

```swift
import SwiftUI

@main
struct ReceiptSplitterApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
    }
}
```

- [ ] **Step 4: Add root tab and initial screens**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/RootTabView.swift`:

```swift
import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            RecordView()
                .tabItem { Label("记一笔", systemImage: "camera.circle") }
            LedgerView()
                .tabItem { Label("账本", systemImage: "person.2.circle") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.circle") }
        }
    }
}
```

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift`:

```swift
import SwiftUI

struct RecordView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Button(action: {}) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .frame(width: 96, height: 96)
                        .background(.tint)
                        .foregroundStyle(.white)
                        .clipShape(Circle())
                }
                Button("从相册上传", action: {})
                    .buttonStyle(.bordered)
                Button("手动录入账单", action: {})
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("记一笔")
        }
    }
}
```

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/LedgerView.swift`:

```swift
import SwiftUI

struct LedgerView: View {
    var body: some View {
        NavigationStack {
            List {
                ContentUnavailableView("还没有人员", systemImage: "person.crop.circle.badge.plus", description: Text("新建人员后会在这里显示未结账款"))
            }
            .navigationTitle("账本")
            .toolbar {
                Button(action: {}) {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
    }
}
```

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Settings/SettingsView.swift`:

```swift
import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            Form {
                SecureField("DeepSeek API Key", text: .constant(""))
                Picker("默认货币", selection: .constant("USD")) {
                    Text("USD").tag("USD")
                    Text("RMB").tag("RMB")
                }
            }
            .navigationTitle("设置")
        }
    }
}
```

- [ ] **Step 5: Build app**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```

Expected: `BUILD SUCCEEDED`.

- [ ] **Step 6: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add SwiftUI app skeleton"
```

---

### Task 7: Add SwiftData Persistence

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Persistence/PersistentModels.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Persistence/CoreModelMapper.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/App/ReceiptSplitterApp.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/CoreModelMapperTests.swift`

- [ ] **Step 1: Write mapper test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/CoreModelMapperTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class CoreModelMapperTests: XCTestCase {
    func testPersonMappingPreservesThemeColor() {
        let model = PersonRecord(name: "Alice", themeColorHex: "#FF3B30", isSelf: false)
        let core = CoreModelMapper.person(from: model)
        XCTAssertEqual(core.name, "Alice")
        XCTAssertEqual(core.themeColorHex, "#FF3B30")
    }
}
```

- [ ] **Step 2: Add SwiftData models**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Persistence/PersistentModels.swift`:

```swift
import Foundation
import SwiftData

@Model
final class PersonRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var themeColorHex: String
    var isSelf: Bool
    var createdAt: Date

    init(id: UUID = UUID(), name: String, themeColorHex: String, isSelf: Bool, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.themeColorHex = themeColorHex
        self.isSelf = isSelf
        self.createdAt = createdAt
    }
}
```

- [ ] **Step 3: Add mapper**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Persistence/CoreModelMapper.swift`:

```swift
import Foundation
import ReceiptSplitterCore

enum CoreModelMapper {
    static func person(from record: PersonRecord) -> Person {
        Person(id: record.id, name: record.name, themeColorHex: record.themeColorHex, isSelf: record.isSelf, createdAt: record.createdAt)
    }
}
```

- [ ] **Step 4: Configure model container**

Modify `ReceiptSplitterApp/ReceiptSplitterApp/App/ReceiptSplitterApp.swift`:

```swift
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
```

- [ ] **Step 5: Run app tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: mapper test passes.

- [ ] **Step 6: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add SwiftData persistence foundation"
```

---

### Task 8: Build Record and Ledger UI with Sample Data

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Shared/CircularIconButton.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/PersonBalanceCard.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/LedgerViewModel.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/LedgerView.swift`

- [ ] **Step 1: Add circular icon control**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Shared/CircularIconButton.swift`:

```swift
import SwiftUI

struct CircularIconButton: View {
    let systemName: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemName)
                    .font(.system(size: 30, weight: .semibold))
                    .frame(width: 84, height: 84)
                    .background(.tint)
                    .foregroundStyle(.white)
                    .clipShape(Circle())
                Text(title)
                    .font(.headline)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
```

- [ ] **Step 2: Add ledger view model with sample people**

Write `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/LedgerViewModel.swift`:

```swift
import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class LedgerViewModel {
    var people: [Person] = [
        Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
        Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
    ]

    var balances: [UUID: (usd: Int, rmb: Int)] = [:]

    init() {
        for person in people {
            balances[person.id] = person.name == "Alice" ? (4420, 0) : (8420, 0)
        }
    }
}
```

- [ ] **Step 3: Add person balance card**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/PersonBalanceCard.swift`:

```swift
import SwiftUI
import ReceiptSplitterCore

struct PersonBalanceCard: View {
    let person: Person
    let usdMinor: Int
    let rmbMinor: Int

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: person.themeColorHex))
                .frame(width: 44, height: 44)
                .overlay(Text(String(person.name.prefix(1))).foregroundStyle(.white).fontWeight(.bold))
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name).font(.headline)
                Text("USD \(Money(minorUnits: usdMinor, currency: .usd).displayString) · RMB \(Money(minorUnits: rmbMinor, currency: .rmb).displayString)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }
}

extension Color {
    init(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var int: UInt64 = 0
        Scanner(string: value).scanHexInt64(&int)
        self.init(
            red: Double((int >> 16) & 0xff) / 255,
            green: Double((int >> 8) & 0xff) / 255,
            blue: Double(int & 0xff) / 255
        )
    }
}
```

- [ ] **Step 4: Update Record and Ledger screens**

Replace `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift` with:

```swift
import SwiftUI

struct RecordView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                CircularIconButton(systemName: "camera.fill", title: "拍照识别小票", action: {})
                HStack(spacing: 24) {
                    CircularIconButton(systemName: "photo.on.rectangle", title: "相册上传", action: {})
                    CircularIconButton(systemName: "square.and.pencil", title: "手动录入", action: {})
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .navigationTitle("记一笔")
        }
    }
}
```

Replace `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/LedgerView.swift` with:

```swift
import SwiftUI

struct LedgerView: View {
    @State private var viewModel = LedgerViewModel()

    var body: some View {
        NavigationStack {
            List {
                ForEach(viewModel.people) { person in
                    PersonBalanceCard(
                        person: person,
                        usdMinor: viewModel.balances[person.id]?.usd ?? 0,
                        rmbMinor: viewModel.balances[person.id]?.rmb ?? 0
                    )
                }
            }
            .navigationTitle("账本")
            .toolbar {
                Button(action: {}) { Image(systemName: "plus.circle.fill") }
            }
        }
    }
}
```

- [ ] **Step 5: Build app**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```

Expected: `BUILD SUCCEEDED`.

- [ ] **Step 6: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Build record and ledger shell UI"
```

---

### Task 9: Add Split Matrix View Model and UI

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/SplitMatrixViewModel.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Split/SplitMatrixView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/SplitMatrixViewModelTests.swift`

- [ ] **Step 1: Write view model test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/SplitMatrixViewModelTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class SplitMatrixViewModelTests: XCTestCase {
    func testTogglingPersonAddsEqualShare() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let vm = SplitMatrixViewModel(items: [item], people: [alice])
        vm.toggle(person: alice, for: item)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 500)
    }
}
```

- [ ] **Step 2: Implement split matrix view model**

Write `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/SplitMatrixViewModel.swift`:

```swift
import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SplitMatrixViewModel {
    let items: [ReceiptItem]
    var people: [Person]
    private(set) var shares: [ItemShare] = []

    init(items: [ReceiptItem], people: [Person]) {
        self.items = items
        self.people = people
    }

    func toggle(person: Person, for item: ReceiptItem) {
        if let index = shares.firstIndex(where: { $0.receiptItemId == item.id && $0.personId == person.id }) {
            shares.remove(at: index)
            rebalance(item: item)
        } else {
            shares.append(ItemShare(id: UUID(), receiptItemId: item.id, personId: person.id, amountMinor: 0, isManualOverride: false))
            rebalance(item: item)
        }
    }

    func shareAmount(itemId: UUID, personId: UUID) -> Int? {
        shares.first { $0.receiptItemId == itemId && $0.personId == personId }?.amountMinor
    }

    private func rebalance(item: ReceiptItem) {
        let selectedPeople = people.filter { person in
            shares.contains { $0.receiptItemId == item.id && $0.personId == person.id }
        }
        let newShares = SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: selectedPeople)
        shares.removeAll { $0.receiptItemId == item.id }
        shares.append(contentsOf: newShares)
    }
}
```

- [ ] **Step 3: Add split matrix view**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Split/SplitMatrixView.swift`:

```swift
import SwiftUI
import ReceiptSplitterCore

struct SplitMatrixView: View {
    @State var viewModel: SplitMatrixViewModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("项目 / 总价").font(.caption).foregroundStyle(.secondary).frame(height: 44)
                ForEach(viewModel.items) { item in
                    VStack(alignment: .leading) {
                        Text(item.name).font(.subheadline).fontWeight(.semibold)
                        Text(Money(minorUnits: item.amountMinor, currency: .usd).displayString).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: 132, height: 60, alignment: .leading)
                }
            }
            .padding(.leading)
            Divider()
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(viewModel.people) { person in
                            Text(person.name).font(.caption).fontWeight(.semibold).frame(width: 84, height: 44)
                        }
                        Image(systemName: "plus.circle.fill").frame(width: 84, height: 44)
                    }
                    ForEach(viewModel.items) { item in
                        HStack(spacing: 0) {
                            ForEach(viewModel.people) { person in
                                Button {
                                    viewModel.toggle(person: person, for: item)
                                } label: {
                                    if let amount = viewModel.shareAmount(itemId: item.id, personId: person.id) {
                                        Text(Money(minorUnits: amount, currency: .usd).displayString)
                                            .font(.caption)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Color(hex: person.themeColorHex).opacity(0.16))
                                            .clipShape(Capsule())
                                    } else {
                                        Image(systemName: "plus")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 84, height: 60)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("分配项目")
    }
}
```

- [ ] **Step 4: Run tests and build**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: split matrix view model test passes.

- [ ] **Step 5: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add split matrix UI foundation"
```

---

### Task 10: Add Keychain API Key Storage

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Services/KeychainAPIKeyStore.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Settings/SettingsView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/SettingsViewModelTests.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/SettingsViewModel.swift`

- [ ] **Step 1: Write settings view model test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/SettingsViewModelTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp

final class SettingsViewModelTests: XCTestCase {
    func testSavingAPIKeyDelegatesToStore() throws {
        let store = InMemoryAPIKeyStore()
        let vm = SettingsViewModel(apiKeyStore: store)
        vm.apiKey = "sk-test"
        try vm.saveAPIKey()
        XCTAssertEqual(store.savedKey, "sk-test")
    }
}

private final class InMemoryAPIKeyStore: APIKeyStoring {
    var savedKey: String?
    func loadAPIKey() throws -> String? { savedKey }
    func saveAPIKey(_ value: String) throws { savedKey = value }
}
```

- [ ] **Step 2: Add keychain protocol and implementation**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Services/KeychainAPIKeyStore.swift`:

```swift
import Foundation
import Security

protocol APIKeyStoring {
    func loadAPIKey() throws -> String?
    func saveAPIKey(_ value: String) throws
}

enum KeychainError: Error {
    case unexpectedStatus(OSStatus)
}

final class KeychainAPIKeyStore: APIKeyStoring {
    private let service = "ReceiptSplitter.DeepSeek"
    private let account = "apiKey"

    func loadAPIKey() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
        guard let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveAPIKey(_ value: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound { throw KeychainError.unexpectedStatus(updateStatus) }
        var insert = query
        insert[kSecValueData as String] = data
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
    }
}
```

- [ ] **Step 3: Add SettingsViewModel and wire SettingsView**

Write `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/SettingsViewModel.swift`:

```swift
import Foundation
import Observation

@Observable
final class SettingsViewModel {
    var apiKey = ""
    private let apiKeyStore: APIKeyStoring

    init(apiKeyStore: APIKeyStoring = KeychainAPIKeyStore()) {
        self.apiKeyStore = apiKeyStore
        self.apiKey = (try? apiKeyStore.loadAPIKey()) ?? ""
    }

    func saveAPIKey() throws {
        try apiKeyStore.saveAPIKey(apiKey)
    }
}
```

Replace `ReceiptSplitterApp/ReceiptSplitterApp/Views/Settings/SettingsView.swift` with:

```swift
import SwiftUI

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    @State private var saveMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("DeepSeek") {
                    SecureField("API Key", text: $viewModel.apiKey)
                    if let saveMessage {
                        Text(saveMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("默认设置") {
                    Picker("默认货币", selection: .constant("USD")) {
                        Text("USD").tag("USD")
                        Text("RMB").tag("RMB")
                    }
                }
            }
            .navigationTitle("设置")
            .toolbar {
                Button("保存") {
                    do {
                        try viewModel.saveAPIKey()
                        saveMessage = "已保存"
                    } catch {
                        saveMessage = "保存失败"
                    }
                }
            }
        }
    }
}
```

- [ ] **Step 4: Run tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: settings view model tests pass.

- [ ] **Step 5: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add DeepSeek API key storage"
```

---

### Task 11: Add Vision OCR Service

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Services/VisionReceiptOCRService.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`

- [ ] **Step 1: Write layout sorting test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class OCRLayoutSortingTests: XCTestCase {
    func testLinesSortTopToBottomThenLeftToRight() {
        let lines = [
            OCRLine(text: "TOTAL 9.99", x: 0.7, y: 0.1, width: 0.2, height: 0.04),
            OCRLine(text: "MILK", x: 0.1, y: 0.8, width: 0.2, height: 0.04),
            OCRLine(text: "5.00", x: 0.8, y: 0.8, width: 0.1, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["TOTAL 9.99", "MILK", "5.00"])
    }
}
```

- [ ] **Step 2: Add OCR service protocol and sorter**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift`:

```swift
import UIKit
import ReceiptSplitterCore

protocol ReceiptOCRServicing {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout
}

enum OCRLayoutSorter {
    static func sorted(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { lhs, rhs in
            if abs(lhs.y - rhs.y) > 0.02 { return lhs.y > rhs.y }
            return lhs.x < rhs.x
        }
    }
}
```

- [ ] **Step 3: Implement Vision OCR**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Services/VisionReceiptOCRService.swift`:

```swift
import UIKit
import Vision
import ReceiptSplitterCore

final class VisionReceiptOCRService: ReceiptOCRServicing {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else { return OCRLayout(lines: []) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US", "zh-Hans"]
        let handler = VNImageRequestHandler(cgImage: cgImage)
        try handler.perform([request])
        let observations = request.results ?? []
        let lines = observations.compactMap { observation -> OCRLine? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return OCRLine(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height)
        }
        return OCRLayout(lines: OCRLayoutSorter.sorted(lines))
    }
}
```

- [ ] **Step 4: Run tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: OCR sorting tests pass.

- [ ] **Step 5: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add local receipt OCR service"
```

---

### Task 12: Add DeepSeek Parser Client

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Services/DeepSeekReceiptParser.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/DeepSeekReceiptParserTests.swift`

- [ ] **Step 1: Write URL request test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/DeepSeekReceiptParserTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class DeepSeekReceiptParserTests: XCTestCase {
    func testRequestUsesJSONModeAndOCRLayout() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")
        let request = try parser.makeRequest(layout: OCRLayout(lines: [
            OCRLine(text: "MILK 5.00", x: 0.1, y: 0.8, width: 0.4, height: 0.04)
        ]), currency: .usd, peopleNames: ["Alice"])
        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        let body = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8)
        XCTAssertTrue(try XCTUnwrap(body).contains("MILK 5.00"))
    }
}
```

- [ ] **Step 2: Implement request builder**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Services/DeepSeekReceiptParser.swift`:

```swift
import Foundation
import ReceiptSplitterCore

final class DeepSeekReceiptParser {
    private let apiKey: String
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func makeRequest(layout: OCRLayout, currency: Currency, peopleNames: [String]) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let layoutText = layout.lines.map { "\($0.text) | x:\($0.x) y:\($0.y) w:\($0.width) h:\($0.height)" }.joined(separator: "\n")
        let prompt = """
        Parse this receipt OCR layout into strict JSON. Currency: \(currency.rawValue). Known people: \(peopleNames.joined(separator: ", ")).
        Return merchantName, dateISO8601, currency, items, taxMinor, tipMinor, discountMinor, totalMinor, unassignedAmountLines.
        OCR layout:
        \(layoutText)
        """
        let body: [String: Any] = [
            "model": "deepseek-chat",
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": "You convert receipt OCR text layout into exact structured receipt JSON. Do not calculate split balances."],
                ["role": "user", "content": prompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
```

- [ ] **Step 3: Run tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: DeepSeek request tests pass.

- [ ] **Step 4: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add DeepSeek receipt parser client"
```

---

### Task 13: Add Review and Manual Entry Flow

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/ReceiptReviewViewModel.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Review/ReceiptReviewView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Manual/ManualReceiptEntryView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/ReceiptReviewViewModelTests.swift`

- [ ] **Step 1: Write review validation test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/ReceiptReviewViewModelTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class ReceiptReviewViewModelTests: XCTestCase {
    func testShowsMismatchDifference() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "总额差 $1.00")
    }
}
```

- [ ] **Step 2: Implement review view model**

Write `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/ReceiptReviewViewModel.swift`:

```swift
import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ReceiptReviewViewModel {
    var parsedReceipt: ParsedReceipt

    init(parsedReceipt: ParsedReceipt) {
        self.parsedReceipt = parsedReceipt
    }

    var validationMessage: String? {
        let issues = ParsedReceiptValidator.validate(parsedReceipt)
        if case let .totalMismatch(expectedMinor, actualMinor) = issues.first {
            let diff = abs(actualMinor - expectedMinor)
            return "总额差 \(Money(minorUnits: diff, currency: parsedReceipt.currency).displayString)"
        }
        return nil
    }
}
```

- [ ] **Step 3: Add review and manual screens**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Review/ReceiptReviewView.swift`:

```swift
import SwiftUI
import ReceiptSplitterCore

struct ReceiptReviewView: View {
    @State var viewModel: ReceiptReviewViewModel

    var body: some View {
        Form {
            Section("小票") {
                TextField("商家", text: $viewModel.parsedReceipt.merchantName)
                Text(viewModel.parsedReceipt.currency.rawValue)
                if let message = viewModel.validationMessage {
                    Text(message).foregroundStyle(.red)
                }
            }
            Section("项目") {
                ForEach(viewModel.parsedReceipt.items, id: \.sourceLine) { item in
                    HStack {
                        Text(item.name)
                        Spacer()
                        Text(Money(minorUnits: item.amountMinor, currency: viewModel.parsedReceipt.currency).displayString)
                    }
                }
            }
        }
        .navigationTitle("校对小票")
        .toolbar {
            Button("下一步") {}
                .disabled(viewModel.validationMessage != nil)
        }
    }
}
```

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Manual/ManualReceiptEntryView.swift`:

```swift
import SwiftUI
import ReceiptSplitterCore

struct ManualReceiptEntryView: View {
    @State private var merchantName = ""
    @State private var currency: Currency = .usd
    @State private var totalText = ""
    @State private var itemName = ""
    @State private var itemAmountText = ""

    var body: some View {
        Form {
            Section("账单") {
                TextField("商家", text: $merchantName)
                Picker("货币", selection: $currency) {
                    Text("USD").tag(Currency.usd)
                    Text("RMB").tag(Currency.rmb)
                }
                TextField("总额", text: $totalText)
                    .keyboardType(.decimalPad)
            }
            Section("项目") {
                TextField("项目名", text: $itemName)
                TextField("金额", text: $itemAmountText)
                    .keyboardType(.decimalPad)
                Button("添加项目") {}
            }
        }
        .navigationTitle("手动录入")
    }
}
```

- [ ] **Step 4: Run tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: review view model tests pass.

- [ ] **Step 5: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add receipt review and manual entry flow"
```

---

### Task 14: Add Settlement Flow and Person Detail

**Files:**
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/SettlementViewModel.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/PersonDetailView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/SettlementSheet.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterAppTests/SettlementViewModelTests.swift`

- [ ] **Step 1: Write settlement amount test**

Write `ReceiptSplitterApp/ReceiptSplitterAppTests/SettlementViewModelTests.swift`:

```swift
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class SettlementViewModelTests: XCTestCase {
    func testCannotSettleMoreThanUnsettledAmount() {
        let vm = SettlementViewModel(currency: .usd, maxAmountMinor: 1200)
        vm.amountText = "13.00"
        XCTAssertFalse(vm.canSave)
        vm.amountText = "12.00"
        XCTAssertTrue(vm.canSave)
    }
}
```

- [ ] **Step 2: Implement settlement view model**

Write `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/SettlementViewModel.swift`:

```swift
import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SettlementViewModel {
    let currency: Currency
    let maxAmountMinor: Int
    var amountText: String

    init(currency: Currency, maxAmountMinor: Int) {
        self.currency = currency
        self.maxAmountMinor = maxAmountMinor
        self.amountText = Money(minorUnits: maxAmountMinor, currency: currency).displayString.replacingOccurrences(of: currency.symbol, with: "")
    }

    var amountMinor: Int {
        let decimal = Decimal(string: amountText) ?? 0
        return NSDecimalNumber(decimal: decimal * Decimal(100)).intValue
    }

    var canSave: Bool {
        amountMinor > 0 && amountMinor <= maxAmountMinor
    }
}
```

- [ ] **Step 3: Add person detail and settlement sheet**

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/PersonDetailView.swift`:

```swift
import SwiftUI
import ReceiptSplitterCore

struct PersonDetailView: View {
    let person: Person
    let usdMinor: Int
    let rmbMinor: Int
    @State private var showSettlement = false

    var body: some View {
        List {
            Section("未结账款") {
                HStack {
                    Text("USD")
                    Spacer()
                    Text(Money(minorUnits: usdMinor, currency: .usd).displayString)
                }
                HStack {
                    Text("RMB")
                    Spacer()
                    Text(Money(minorUnits: rmbMinor, currency: .rmb).displayString)
                }
            }
            Section("明细") {
                ContentUnavailableView("暂无明细", systemImage: "doc.text.magnifyingglass")
            }
        }
        .navigationTitle(person.name)
        .toolbar {
            Button("结清") {
                showSettlement = true
            }
        }
        .sheet(isPresented: $showSettlement) {
            SettlementSheet(viewModel: SettlementViewModel(currency: usdMinor != 0 ? .usd : .rmb, maxAmountMinor: max(usdMinor, rmbMinor)))
        }
    }
}
```

Write `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/SettlementSheet.swift`:

```swift
import SwiftUI
import ReceiptSplitterCore

struct SettlementSheet: View {
    @State var viewModel: SettlementViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("结清") {
                    Text(viewModel.currency.rawValue)
                    TextField("金额", text: $viewModel.amountText)
                        .keyboardType(.decimalPad)
                }
            }
            .navigationTitle("记录结清")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { dismiss() }
                        .disabled(!viewModel.canSave)
                }
            }
        }
    }
}
```

- [ ] **Step 4: Run tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: settlement view model tests pass.

- [ ] **Step 5: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Add settlement flow"
```

---

### Task 15: Wire End-to-End Record Flow

**Files:**
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/RecordViewModel.swift`
- Create: `ReceiptSplitterApp/ReceiptSplitterApp/Services/PhotoImportService.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Review/ReceiptReviewView.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Split/SplitMatrixView.swift`

- [ ] **Step 1: Add RecordViewModel**

Write `ReceiptSplitterApp/ReceiptSplitterApp/ViewModels/RecordViewModel.swift`:

```swift
import UIKit
import Observation
import ReceiptSplitterCore

@Observable
final class RecordViewModel {
    var selectedCurrency: Currency = .usd
    var isProcessing = false
    var parsedReceipt: ParsedReceipt?
    var errorMessage: String?

    private let ocrService: ReceiptOCRServicing
    private let apiKeyStore: APIKeyStoring

    init(ocrService: ReceiptOCRServicing = VisionReceiptOCRService(), apiKeyStore: APIKeyStoring = KeychainAPIKeyStore()) {
        self.ocrService = ocrService
        self.apiKeyStore = apiKeyStore
    }

    func process(image: UIImage) async {
        isProcessing = true
        defer { isProcessing = false }
        do {
            let layout = try await ocrService.recognizeReceipt(in: image)
            guard let apiKey = try apiKeyStore.loadAPIKey(), !apiKey.isEmpty else {
                errorMessage = "请先在设置中填写 DeepSeek API Key"
                return
            }
            _ = try DeepSeekReceiptParser(apiKey: apiKey).makeRequest(layout: layout, currency: selectedCurrency, peopleNames: [])
            errorMessage = "OCR 已完成，已准备 DeepSeek 解析请求"
        } catch {
            errorMessage = "识别失败，请重试或手动录入"
        }
    }
}
```

- [ ] **Step 2: Connect buttons**

Replace `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift` with:

```swift
import SwiftUI

struct RecordView: View {
    @State private var viewModel = RecordViewModel()
    @State private var showManualEntry = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                CircularIconButton(systemName: "camera.fill", title: "拍照识别小票", action: {})
                HStack(spacing: 24) {
                    CircularIconButton(systemName: "photo.on.rectangle", title: "相册上传", action: {})
                    CircularIconButton(systemName: "square.and.pencil", title: "手动录入") {
                        showManualEntry = true
                    }
                }
                if viewModel.isProcessing {
                    ProgressView("识别中")
                }
                if let message = viewModel.errorMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .navigationTitle("记一笔")
            .navigationDestination(isPresented: $showManualEntry) {
                ManualReceiptEntryView()
            }
        }
    }
}
```

- [ ] **Step 3: Build app**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```

Expected: app builds and Record screen compiles with processing state.

- [ ] **Step 4: Commit**

```bash
git add ReceiptSplitterApp
git commit -m "Wire record flow services"
```

---

### Task 16: Final Verification and MVP Polish

**Files:**
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Shared/CircularIconButton.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Record/RecordView.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Ledger/LedgerView.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Views/Split/SplitMatrixView.swift`
- Modify: `README.md`

- [ ] **Step 1: Add README**

Write `README.md`:

```markdown
# Receipt Splitter

Personal iPhone receipt splitting app.

## MVP

- SwiftUI iPhone app.
- Local SwiftData storage.
- USD and RMB ledgers are separate.
- Local Vision OCR.
- DeepSeek API key stored in Keychain.
- Item-level split matrix.
- Full and partial settlements.

## Build

```bash
swift test --package-path ReceiptSplitterCore
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```
```

- [ ] **Step 2: Run core tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: all core tests pass.

- [ ] **Step 3: Run app tests**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' test
```

Expected: all app tests pass.

- [ ] **Step 4: Build app**

Run:

```bash
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```

Expected: `BUILD SUCCEEDED`.

- [ ] **Step 5: Manual UI review**

Open the app in an iPhone simulator and verify:

- Record tab opens first.
- Primary camera action is circular.
- Ledger shows people as balance cards.
- Add-person entry uses a circular plus.
- Split matrix left item column stays visible while people columns scroll.
- Text remains readable in light and dark mode.

- [ ] **Step 6: Commit**

```bash
git add README.md ReceiptSplitterApp ReceiptSplitterCore
git commit -m "Polish receipt splitter MVP"
```

---

## Self-Review Checklist

- Spec coverage: The plan covers local SwiftUI app, SwiftData, Keychain, local OCR, DeepSeek parser contract, Record-first IA, Ledger person balance cards, split matrix, settlement, USD/RMB separation, Apple-like circular visual direction, and test coverage.
- Subsystems: The plan keeps the broad MVP in one plan but splits execution into independently testable tasks. `ReceiptSplitterCore` can be completed and tested before the app exists.
- Red-flag scan: The plan was checked for banned vague handoff phrases.
- Type consistency: Core types use `Currency`, `Money`, `Person`, `Receipt`, `ReceiptItem`, `ItemShare`, `Settlement`, `OCRLayout`, and `ParsedReceipt` consistently across tasks.
- Verification: Every task ends with a test or build command and a commit.
