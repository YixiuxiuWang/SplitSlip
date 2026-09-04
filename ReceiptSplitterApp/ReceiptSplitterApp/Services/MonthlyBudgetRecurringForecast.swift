import Foundation
import ReceiptSplitterCore

/// 月度预算卡上「还没发生」的定期账单。
///
/// 固定金额才进 `upcomingFixedMinor`。浮动（`amountMinor == nil`）只计
/// 本月已到期、等用户填数的条数——上一期多少、平均值，这里都不看。
struct MonthlyBudgetRecurringForecast: Equatable, Sendable {
    var upcomingFixedMinor: Int
    var pendingFloatingCount: Int

    static let empty = MonthlyBudgetRecurringForecast(upcomingFixedMinor: 0, pendingFloatingCount: 0)

    static func make(
        bills: [RecurringBill],
        pendingEntries: [PendingRecurringAmountEntry],
        currency: Currency,
        now: Date,
        calendar: Calendar
    ) -> MonthlyBudgetRecurringForecast {
        guard let monthEnd = endOfMonthNoon(containing: now, calendar: calendar) else {
            return .empty
        }

        var upcomingFixedMinor = 0
        for bill in bills {
            guard !bill.isPaused, bill.currency == currency else { continue }
            let remainingThisMonth = RecurringBillScheduler.occurrences(
                of: bill,
                upTo: monthEnd,
                calendar: calendar
            ).filter { calendar.isDate($0, equalTo: now, toGranularity: .month) }
            guard let amount = bill.amountMinor, amount > 0 else { continue }
            upcomingFixedMinor += amount * remainingThisMonth.count
        }

        let pendingFloatingCount = pendingEntries.filter { entry in
            guard calendar.isDate(entry.occurrence, equalTo: now, toGranularity: .month),
                  let bill = bills.first(where: { $0.id == entry.billId }),
                  bill.currency == currency
            else { return false }
            return (bill.amountMinor ?? 0) <= 0
        }.count

        return MonthlyBudgetRecurringForecast(
            upcomingFixedMinor: upcomingFixedMinor,
            pendingFloatingCount: pendingFloatingCount
        )
    }

    /// 已花 + 未发生固定支出 − 预算。未超预算时为 0。
    /// 只做加法，不改「实际超支」判定——那条仍只看已花。
    func projectedOverMinor(spentMinor: Int, budgetMinor: Int) -> Int {
        max(0, spentMinor + upcomingFixedMinor - budgetMinor)
    }

    /// 给预算卡用的第二层说明。实际已超时不改口吻（那一态自己会说超支）；
    /// 实际未超、预计会超时必须把超了多少算出来，不能让用户自己加。
    func forecastMessage(spentMinor: Int, budgetMinor: Int, currency: Currency) -> (text: String, isWarning: Bool)? {
        let actuallyOver = spentMinor > budgetMinor
        let projectedOver = projectedOverMinor(spentMinor: spentMinor, budgetMinor: budgetMinor)
        if !actuallyOver, projectedOver > 0 {
            return (
                "按固定支出算，本月预计超支 \(Money(minorUnits: projectedOver, currency: currency).displayString)",
                true
            )
        }
        if upcomingFixedMinor > 0 {
            return (
                "另有 \(Money(minorUnits: upcomingFixedMinor, currency: currency).displayString) 固定支出未发生",
                false
            )
        }
        return nil
    }

    private static func endOfMonthNoon(containing now: Date, calendar: Calendar) -> Date? {
        guard let month = calendar.dateInterval(of: .month, for: now),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end) else {
            return nil
        }
        var components = calendar.dateComponents([.era, .year, .month, .day], from: lastDay)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.hour = 12
        components.minute = 0
        components.second = 0
        components.nanosecond = 0
        return calendar.date(from: components)
    }
}
