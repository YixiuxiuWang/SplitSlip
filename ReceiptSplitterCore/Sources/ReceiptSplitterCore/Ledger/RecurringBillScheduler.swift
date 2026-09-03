import Foundation

/// Expands recurring bill templates into due dates without reading clocks or
/// process-wide calendar/time-zone state.
public enum RecurringBillScheduler {
    /// Returns ungenerated occurrences in ascending order through `now`.
    ///
    /// Occurrences are local civil dates in the supplied calendar, represented
    /// at local 12:00 to avoid midnight and daylight-saving transitions.
    /// `startDate` is occurrence zero and is included when its local date is due.
    /// `now` and `endDate` are inclusive by local date: a bill is due throughout
    /// its named day, which lets a foreground-only app generate it when opened
    /// that morning. `lastGeneratedOccurrence` is exclusive by local date.
    ///
    /// The caller advances `lastGeneratedOccurrence` after consuming the result;
    /// this pure function never mutates the bill. Invalid schedule values return
    /// an empty array rather than trapping or risking a non-terminating loop.
    public static func occurrences(
        of bill: RecurringBill,
        upTo now: Date,
        calendar: Calendar
    ) -> [Date] {
        guard !bill.isPaused else { return [] }

        let every: Int
        let anchorDay: Int
        switch bill.schedule {
        case let .monthly(monthInterval, day):
            every = monthInterval
            anchorDay = day
        }

        guard every >= 1, (1...31).contains(anchorDay) else { return [] }
        guard compare(bill.startDate, to: now, calendar: calendar) != .orderedDescending else {
            return []
        }
        guard var month = monthStart(containing: bill.startDate, calendar: calendar),
              var occurrence = localNoon(on: bill.startDate, calendar: calendar) else {
            return []
        }

        var result: [Date] = []

        while compare(occurrence, to: now, calendar: calendar) != .orderedDescending {
            if let endDate = bill.endDate,
               compare(occurrence, to: endDate, calendar: calendar) == .orderedDescending {
                break
            }

            let isAfterWatermark = bill.lastGeneratedOccurrence.map {
                compare(occurrence, to: $0, calendar: calendar) == .orderedDescending
            } ?? true
            if isAfterWatermark {
                result.append(occurrence)
            }

            guard let nextMonth = calendar.date(byAdding: .month, value: every, to: month),
                  nextMonth > month,
                  let nextOccurrence = anchoredNoon(
                    inMonthContaining: nextMonth,
                    anchorDay: anchorDay,
                    calendar: calendar
                  ) else {
                break
            }
            month = nextMonth
            occurrence = nextOccurrence
        }

        return result
    }

    private static func compare(
        _ lhs: Date,
        to rhs: Date,
        calendar: Calendar
    ) -> ComparisonResult {
        calendar.compare(lhs, to: rhs, toGranularity: .day)
    }

    private static func localNoon(on date: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.hour = 12
        components.minute = 0
        components.second = 0
        components.nanosecond = 0
        return calendar.date(from: components)
    }

    private static func monthStart(containing date: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.era, .year, .month], from: date)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.day = 1
        components.hour = 12
        components.minute = 0
        components.second = 0
        components.nanosecond = 0
        return calendar.date(from: components)
    }

    private static func anchoredNoon(
        inMonthContaining month: Date,
        anchorDay: Int,
        calendar: Calendar
    ) -> Date? {
        guard let validDays = calendar.range(of: .day, in: .month, for: month),
              let lastDay = validDays.last else {
            return nil
        }

        var components = calendar.dateComponents([.era, .year, .month], from: month)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.day = min(anchorDay, lastDay)
        components.hour = 12
        components.minute = 0
        components.second = 0
        components.nanosecond = 0
        return calendar.date(from: components)
    }
}
