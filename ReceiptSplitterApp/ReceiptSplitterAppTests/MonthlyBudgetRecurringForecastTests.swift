import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class MonthlyBudgetRecurringForecastTests: XCTestCase {
    private var pacificCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.calendar = pacificCalendar
        components.timeZone = pacificCalendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return pacificCalendar.date(from: components)!
    }

    private func bill(
        id: String,
        amountMinor: Int?,
        currency: Currency = .usd,
        anchorDay: Int = 15,
        startDate: Date? = nil,
        isPaused: Bool = false,
        lastGeneratedOccurrence: Date? = nil
    ) -> RecurringBill {
        let start = startDate ?? date(2026, 1, 15)
        return RecurringBill(
            id: UUID(uuidString: id)!,
            displayName: "账单",
            currency: currency,
            payerPersonId: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            category: .home,
            amountMinor: amountMinor,
            schedule: .monthly(every: 1, anchorDay: anchorDay),
            startDate: start,
            endDate: nil,
            isPaused: isPaused,
            lastGeneratedOccurrence: lastGeneratedOccurrence,
            note: nil,
            createdAt: start
        )
    }

    private func forecast(
        bills: [RecurringBill],
        pending: [PendingRecurringAmountEntry] = [],
        now: Date = Date()
    ) -> MonthlyBudgetRecurringForecast {
        MonthlyBudgetRecurringForecast.make(
            bills: bills,
            pendingEntries: pending,
            currency: .usd,
            now: now,
            calendar: pacificCalendar
        )
    }

    func testFixedOccurrenceLaterThisMonthCountsAmount() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 185_000,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        let result = forecast(bills: [rent], now: date(2026, 9, 3))
        XCTAssertEqual(result.upcomingFixedMinor, 185_000)
        XCTAssertEqual(result.pendingFloatingCount, 0)
    }

    func testFloatingOccurrenceDoesNotCountAmountEvenWhenAnotherBillHasHistory() {
        let water = bill(
            id: "00000000-0000-0000-0000-0000000000A2",
            amountMinor: nil,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        let lastMonthWater = bill(
            id: "00000000-0000-0000-0000-0000000000A9",
            amountMinor: 8_800,
            lastGeneratedOccurrence: date(2026, 9, 15)
        )
        let result = forecast(bills: [water, lastMonthWater], now: date(2026, 9, 3))
        XCTAssertEqual(result.upcomingFixedMinor, 0, "浮动绝不能拿上一期或别的账单去猜")
    }

    func testAlreadyGeneratedThisMonthIsNotUpcoming() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 185_000,
            lastGeneratedOccurrence: date(2026, 9, 15)
        )
        let result = forecast(bills: [rent], now: date(2026, 9, 16))
        XCTAssertEqual(result.upcomingFixedMinor, 0)
    }

    func testPausedBillIsIgnored() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 185_000,
            isPaused: true,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        XCTAssertEqual(forecast(bills: [rent], now: date(2026, 9, 3)).upcomingFixedMinor, 0)
    }

    func testOtherCurrencyIsIgnored() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 185_000,
            currency: .rmb,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        XCTAssertEqual(forecast(bills: [rent], now: date(2026, 9, 3)).upcomingFixedMinor, 0)
    }

    func testNilWatermarkOnlyCountsThisMonthNotEarlierOccurrences() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 100_000,
            lastGeneratedOccurrence: nil
        )
        let result = forecast(bills: [rent], now: date(2026, 9, 3))
        XCTAssertEqual(result.upcomingFixedMinor, 100_000, "水位线为空时只能算本月这一期，不能把 1 月到 8 月都加进来")
    }

    func testZeroAmountIsNotCountedAsFixed() {
        let zero = bill(
            id: "00000000-0000-0000-0000-0000000000A3",
            amountMinor: 0,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        XCTAssertEqual(forecast(bills: [zero], now: date(2026, 9, 3)).upcomingFixedMinor, 0)
    }

    func testPendingFloatingThisMonthCountsAsCountOnly() {
        let waterId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let water = bill(
            id: waterId.uuidString,
            amountMinor: nil,
            lastGeneratedOccurrence: date(2026, 9, 1)
        )
        let pending = PendingRecurringAmountEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
            billId: waterId,
            occurrence: date(2026, 9, 1)
        )
        let result = forecast(bills: [water], pending: [pending], now: date(2026, 9, 3))
        XCTAssertEqual(result.upcomingFixedMinor, 0)
        XCTAssertEqual(result.pendingFloatingCount, 1)
    }

    func testPendingFromAnotherMonthIsIgnored() {
        let waterId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let water = bill(id: waterId.uuidString, amountMinor: nil)
        let pending = PendingRecurringAmountEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
            billId: waterId,
            occurrence: date(2026, 8, 15)
        )
        XCTAssertEqual(
            forecast(bills: [water], pending: [pending], now: date(2026, 9, 3)).pendingFloatingCount,
            0
        )
    }

    func testProjectedOverAmountDoesTheAdditionSoTheUIDoesNotHaveTo() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 185_000,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        let result = forecast(bills: [rent], now: date(2026, 9, 3))
        XCTAssertEqual(result.projectedOverMinor(spentMinor: 168_000, budgetMinor: 200_000), 153_000)
        XCTAssertEqual(result.projectedOverMinor(spentMinor: 168_000, budgetMinor: 400_000), 0)
    }

    func testForecastMessageNamesProjectedOverWithoutMixingIntoActualRemainder() {
        let rent = bill(
            id: "00000000-0000-0000-0000-0000000000A1",
            amountMinor: 185_000,
            lastGeneratedOccurrence: date(2026, 8, 15)
        )
        let result = forecast(bills: [rent], now: date(2026, 9, 3))
        let warning = result.forecastMessage(spentMinor: 168_000, budgetMinor: 200_000, currency: .usd)
        XCTAssertEqual(warning?.isWarning, true)
        XCTAssertEqual(
            warning?.text,
            "按固定支出算，本月预计超支 \(Money(minorUnits: 153_000, currency: .usd).displayString)"
        )

        let safe = result.forecastMessage(spentMinor: 168_000, budgetMinor: 400_000, currency: .usd)
        XCTAssertEqual(safe?.isWarning, false)
        XCTAssertEqual(
            safe?.text,
            "另有 \(Money(minorUnits: 185_000, currency: .usd).displayString) 固定支出未发生"
        )

        let alreadyOver = result.forecastMessage(spentMinor: 168_000, budgetMinor: 120_000, currency: .usd)
        XCTAssertEqual(alreadyOver?.isWarning, false)
        XCTAssertEqual(
            alreadyOver?.text,
            "另有 \(Money(minorUnits: 185_000, currency: .usd).displayString) 固定支出未发生"
        )
    }
}
