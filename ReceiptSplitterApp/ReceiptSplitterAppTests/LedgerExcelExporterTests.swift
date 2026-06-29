import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class LedgerExcelExporterTests: XCTestCase {
    func testExportsWorkbookWithLedgerSheetsAndRows() throws {
        let selfPerson = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "我",
            themeColorHex: "#5B7F75",
            isSelf: true,
            createdAt: date(year: 2026, month: 1, day: 1)
        )
        let alex = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Alex",
            themeColorHex: "#5C96B1",
            isSelf: false,
            createdAt: date(year: 2026, month: 1, day: 2)
        )
        let receiptId = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let itemId = UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe & Tea",
            date: date(year: 2026, month: 5, day: 5),
            currency: .usd,
            payerPersonId: selfPerson.id,
            source: .manual,
            rawTotalMinor: 1400,
            taxMinor: 80,
            tipMinor: 120,
            discountMinor: 50,
            rawOCRLayout: nil,
            createdAt: date(year: 2026, month: 5, day: 5),
            updatedAt: date(year: 2026, month: 5, day: 6)
        )
        let item = ReceiptItem(
            id: itemId,
            receiptId: receiptId,
            name: "拿铁",
            quantity: 1,
            amountMinor: 1250,
            sourceLineReference: "LATTE 12.50"
        )
        let share = ItemShare(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000301")!,
            receiptItemId: itemId,
            personId: alex.id,
            amountMinor: 1250,
            isManualOverride: false
        )
        let settlement = Settlement(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000401")!,
            fromPersonId: alex.id,
            toPersonId: selfPerson.id,
            currency: .usd,
            amountMinor: 300,
            date: date(year: 2026, month: 5, day: 7),
            note: "微信",
            createdAt: date(year: 2026, month: 5, day: 7)
        )
        let viewModel = LedgerViewModel(
            selfPerson: selfPerson,
            people: [alex],
            initialBalances: [alex.id: .zero],
            settlements: [settlement],
            receipts: [receipt],
            receiptItems: [item],
            itemShares: [share]
        )

        let data = try LedgerExcelExporter.makeWorkbookData(from: viewModel)

        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        assertContains("xl/workbook.xml", in: data)
        assertContains("xl/worksheets/sheet1.xml", in: data)
        assertContains("账单汇总", in: data)
        assertContains("项目明细", in: data)
        assertContains("分账明细", in: data)
        assertContains("结算记录", in: data)
        assertContains("成员余额", in: data)
        assertContains("小费/费用", in: data)
        assertContains("Cafe &amp; Tea", in: data)
        assertContains("拿铁", in: data)
        assertContains("LATTE 12.50", in: data)
        assertContains("Alex", in: data)
        assertContains("微信", in: data)
        assertContains("12.50", in: data)
        assertContains("11.00", in: data)
    }

    func testPersonWorkbookContainsOnlyThatPersonsOwingDetail() throws {
        let selfPerson = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: date(year: 2026, month: 1, day: 1)
        )
        let alex = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Alex", themeColorHex: "#5C96B1", isSelf: false, createdAt: date(year: 2026, month: 1, day: 2)
        )
        let bob = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            name: "Bob", themeColorHex: "#D88090", isSelf: false, createdAt: date(year: 2026, month: 1, day: 3)
        )
        let receiptId = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let alexItemId = UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
        let bobItemId = UUID(uuidString: "00000000-0000-0000-0000-000000000202")!
        let receipt = Receipt(
            id: receiptId, merchantName: "Hotpot", date: date(year: 2026, month: 5, day: 5), currency: .usd,
            payerPersonId: selfPerson.id, source: .manual, rawTotalMinor: 3000, taxMinor: 0, tipMinor: 0, discountMinor: 0,
            rawOCRLayout: nil, createdAt: date(year: 2026, month: 5, day: 5), updatedAt: date(year: 2026, month: 5, day: 5)
        )
        let alexItem = ReceiptItem(id: alexItemId, receiptId: receiptId, name: "牛肉卷", quantity: 1, amountMinor: 2000, sourceLineReference: nil)
        let bobItem = ReceiptItem(id: bobItemId, receiptId: receiptId, name: "虾滑", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let viewModel = LedgerViewModel(
            selfPerson: selfPerson, people: [alex, bob], initialBalances: [:],
            receipts: [receipt], receiptItems: [alexItem, bobItem],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: alexItemId, personId: alex.id, amountMinor: 2000, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: bobItemId, personId: bob.id, amountMinor: 1000, isManualOverride: false)
            ]
        )

        let data = try LedgerExcelExporter.makePersonWorkbookData(from: viewModel, person: alex)

        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        assertContains("汇总", in: data)
        assertContains("账单", in: data)
        assertContains("项目明细", in: data)
        assertContains("Hotpot", in: data)
        assertContains("牛肉卷", in: data)
        assertContains("Alex 欠我", in: data)
        assertContains("20.00", in: data)
        let haystack = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(haystack.contains("虾滑"), "Bob 的项目不应出现在 Alex 的导出里")
    }

    func testPersonItemSheetShowsFullPriceShareSubtotalAndTotal() throws {
        let selfPerson = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: date(year: 2026, month: 1, day: 1)
        )
        let alex = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Alex", themeColorHex: "#5C96B1", isSelf: false, createdAt: date(year: 2026, month: 1, day: 2)
        )
        let receiptId = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let eggId = UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
        let milkId = UUID(uuidString: "00000000-0000-0000-0000-000000000202")!
        let receipt = Receipt(
            id: receiptId, merchantName: "Costco", date: date(year: 2026, month: 5, day: 5), currency: .usd,
            payerPersonId: selfPerson.id, source: .manual, rawTotalMinor: 2300, taxMinor: 200, tipMinor: 0, discountMinor: 0,
            rawOCRLayout: nil, createdAt: date(year: 2026, month: 5, day: 5), updatedAt: date(year: 2026, month: 5, day: 5)
        )
        let egg = ReceiptItem(id: eggId, receiptId: receiptId, name: "鸡蛋", quantity: 1, amountMinor: 1300, sourceLineReference: nil)
        let milk = ReceiptItem(id: milkId, receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 800, sourceLineReference: nil)
        let viewModel = LedgerViewModel(
            selfPerson: selfPerson, people: [alex], initialBalances: [:],
            receipts: [receipt], receiptItems: [egg, milk],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: eggId, personId: alex.id, amountMinor: 650, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: milkId, personId: alex.id, amountMinor: 400, isManualOverride: false)
            ]
        )

        let data = try LedgerExcelExporter.makePersonWorkbookData(from: viewModel, person: alex)

        // Enhanced 项目明细: full price next to this person's share, a per-merchant
        // subtotal, and a per-currency grand total.
        assertContains("原价", in: data)
        assertContains("Alex 分摊", in: data)
        assertContains("鸡蛋", in: data)
        assertContains("13.00", in: data) // 鸡蛋 full price
        assertContains("6.50", in: data)  // Alex's share of 鸡蛋
        assertContains("税费/小费/折扣分摊", in: data)
        assertContains("Costco 小计", in: data)
        assertContains("总计 · USD", in: data)
    }

    func testWritesWorkbookToXlsxFile() throws {
        let person = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Alex",
            themeColorHex: "#5C96B1",
            isSelf: false,
            createdAt: date(year: 2026, month: 1, day: 2)
        )
        let viewModel = LedgerViewModel(people: [person], initialBalances: [person.id: CurrencyBalanceTotals(usd: 1250, rmb: 0)])
        let outputDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)

        let url = try LedgerExcelExporter.writeWorkbook(from: viewModel, to: outputDirectory)

        XCTAssertEqual(url.pathExtension, "xlsx")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let data = try Data(contentsOf: url)
        assertContains("成员余额", in: data)
        assertContains("12.50", in: data)
    }

    private func assertContains(_ needle: String, in data: Data, file: StaticString = #filePath, line: UInt = #line) {
        let haystack = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(haystack.contains(needle), "Expected exported workbook to contain \(needle)", file: file, line: line)
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        return components.date!
    }
}
