import XCTest
@testable import ReceiptSplitterCore

final class RecurringBillSchedulerTests: XCTestCase {
    private var pacificCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 12,
        calendar: Calendar? = nil
    ) -> Date {
        let calendar = calendar ?? pacificCalendar
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components)!
    }

    private func bill(
        startDate: Date,
        schedule: RecurringSchedule = .monthly(every: 1, anchorDay: 15),
        amountMinor: Int? = 1_299,
        endDate: Date? = nil,
        isPaused: Bool = false,
        lastGeneratedOccurrence: Date? = nil
    ) -> RecurringBill {
        RecurringBill(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            displayName: "Netflix",
            currency: .usd,
            payerPersonId: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            category: .entertainment,
            amountMinor: amountMinor,
            schedule: schedule,
            startDate: startDate,
            endDate: endDate,
            isPaused: isPaused,
            lastGeneratedOccurrence: lastGeneratedOccurrence,
            note: "family plan",
            createdAt: startDate
        )
    }

    private func localStamps(
        _ dates: [Date],
        calendar: Calendar? = nil
    ) -> [[Int]] {
        let calendar = calendar ?? pacificCalendar
        return dates.map { value in
            let parts = calendar.dateComponents([.year, .month, .day, .hour], from: value)
            return [parts.year!, parts.month!, parts.day!, parts.hour!]
        }
    }

    func testAnchorDayThirtyOneClampsForFebruaryAndRecoversInMarchIncludingLeapYear() {
        let calendar = pacificCalendar
        let ordinary = bill(
            startDate: date(2025, 1, 31),
            schedule: .monthly(every: 1, anchorDay: 31)
        )
        let leapYear = bill(
            startDate: date(2024, 1, 31),
            schedule: .monthly(every: 1, anchorDay: 31)
        )

        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: ordinary,
                upTo: date(2025, 3, 31),
                calendar: calendar
            )),
            [[2025, 1, 31, 12], [2025, 2, 28, 12], [2025, 3, 31, 12]]
        )
        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: leapYear,
                upTo: date(2024, 3, 31),
                calendar: calendar
            )),
            [[2024, 1, 31, 12], [2024, 2, 29, 12], [2024, 3, 31, 12]]
        )
    }

    func testNilWaterlineIncludesStartDateAndAdvancedWaterlineMakesSecondCallEmpty() {
        let calendar = pacificCalendar
        let start = date(2025, 1, 15, hour: 8)
        var template = bill(startDate: start)

        let firstPass = RecurringBillScheduler.occurrences(
            of: template,
            upTo: date(2025, 3, 15, hour: 8),
            calendar: calendar
        )

        XCTAssertEqual(
            localStamps(firstPass),
            [[2025, 1, 15, 12], [2025, 2, 15, 12], [2025, 3, 15, 12]],
            "A nil watermark starts with startDate's local day"
        )

        template.lastGeneratedOccurrence = firstPass.last
        XCTAssertTrue(RecurringBillScheduler.occurrences(
            of: template,
            upTo: date(2025, 3, 15, hour: 8),
            calendar: calendar
        ).isEmpty)
    }

    func testIncrementalGenerationMatchesBatchAcrossIrregularCheckpointsIncludingNinetyFiveDays() {
        let calendar = pacificCalendar
        let start = date(2024, 1, 31)
        let horizon = date(2025, 7, 31)
        let template = bill(
            startDate: start,
            schedule: .monthly(every: 1, anchorDay: 31)
        )
        let batch = RecurringBillScheduler.occurrences(
            of: template,
            upTo: horizon,
            calendar: calendar
        )

        var incrementalTemplate = template
        var incremental: [Date] = []
        var checkpoint = start
        let stepDays = [3, 40, 1, 95, 11, 62, 2, 127]
        var stepIndex = 0

        while true {
            let chunk = RecurringBillScheduler.occurrences(
                of: incrementalTemplate,
                upTo: checkpoint,
                calendar: calendar
            )
            incremental.append(contentsOf: chunk)
            if let last = chunk.last {
                incrementalTemplate.lastGeneratedOccurrence = last
            }

            if calendar.compare(checkpoint, to: horizon, toGranularity: .day) != .orderedAscending {
                break
            }

            let proposed = calendar.date(
                byAdding: .day,
                value: stepDays[stepIndex % stepDays.count],
                to: checkpoint
            )!
            checkpoint = calendar.compare(proposed, to: horizon, toGranularity: .day) == .orderedDescending
                ? horizon
                : proposed
            stepIndex += 1
        }

        XCTAssertEqual(incremental, batch, "Incremental generation must neither duplicate nor omit dates")
    }

    func testCatchUpAfterThreeMonthsReturnsExactlyThreeOccurrencesInAscendingOrder() {
        let calendar = pacificCalendar
        let start = date(2025, 1, 10)
        let template = bill(
            startDate: start,
            schedule: .monthly(every: 1, anchorDay: 10),
            lastGeneratedOccurrence: start
        )

        let occurrences = RecurringBillScheduler.occurrences(
            of: template,
            upTo: date(2025, 4, 10),
            calendar: calendar
        )

        XCTAssertEqual(occurrences.count, 3)
        XCTAssertEqual(
            localStamps(occurrences),
            [[2025, 2, 10, 12], [2025, 3, 10, 12], [2025, 4, 10, 12]]
        )
        XCTAssertTrue(zip(occurrences, occurrences.dropFirst()).allSatisfy(<))
    }

    func testCurrentDueDateIsIncludedByLocalDayAndNextMonthIsNotGenerated() {
        let calendar = pacificCalendar
        let template = bill(startDate: date(2025, 1, 15, hour: 20))

        XCTAssertTrue(RecurringBillScheduler.occurrences(
            of: template,
            upTo: date(2025, 1, 14, hour: 23),
            calendar: calendar
        ).isEmpty)
        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: template,
                upTo: date(2025, 3, 15, hour: 8),
                calendar: calendar
            )),
            [[2025, 1, 15, 12], [2025, 2, 15, 12], [2025, 3, 15, 12]]
        )
    }

    func testPausedBillReturnsNoOccurrences() {
        let template = bill(
            startDate: date(2025, 1, 15),
            isPaused: true
        )

        XCTAssertTrue(RecurringBillScheduler.occurrences(
            of: template,
            upTo: date(2025, 12, 31),
            calendar: pacificCalendar
        ).isEmpty)
    }

    func testEndDateIsInclusiveByLocalDayAndLaterOccurrencesAreExcluded() {
        let calendar = pacificCalendar
        let template = bill(
            startDate: date(2025, 1, 31),
            schedule: .monthly(every: 1, anchorDay: 31),
            endDate: date(2025, 2, 28, hour: 0)
        )

        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: template,
                upTo: date(2025, 4, 30),
                calendar: calendar
            )),
            [[2025, 1, 31, 12], [2025, 2, 28, 12]]
        )
    }

    func testOccurrencesStayAtLocalNoonAcrossSpringAndFallDSTTransitionSundays() {
        let calendar = pacificCalendar
        let spring = bill(
            startDate: date(2025, 2, 9),
            schedule: .monthly(every: 1, anchorDay: 9)
        )
        let fall = bill(
            startDate: date(2025, 10, 2),
            schedule: .monthly(every: 1, anchorDay: 2)
        )

        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: spring,
                upTo: date(2025, 4, 9),
                calendar: calendar
            )),
            [[2025, 2, 9, 12], [2025, 3, 9, 12], [2025, 4, 9, 12]],
            "March 9 is the 2025 spring-forward Sunday in Los Angeles"
        )
        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: fall,
                upTo: date(2025, 12, 2),
                calendar: calendar
            )),
            [[2025, 10, 2, 12], [2025, 11, 2, 12], [2025, 12, 2, 12]],
            "November 2 is the 2025 fall-back Sunday in Los Angeles"
        )
    }

    func testQuarterlyIntervalRemainsBasedOnStartDateAfterClampedOccurrence() {
        let calendar = pacificCalendar
        let template = bill(
            startDate: date(2025, 1, 31),
            schedule: .monthly(every: 3, anchorDay: 31),
            lastGeneratedOccurrence: date(2025, 4, 30)
        )

        XCTAssertEqual(
            localStamps(RecurringBillScheduler.occurrences(
                of: template,
                upTo: date(2025, 10, 31),
                calendar: calendar
            )),
            [[2025, 7, 31, 12], [2025, 10, 31, 12]]
        )
    }

    func testFixedAndFloatingAmountsExposeWhetherAmountInputIsRequired() {
        let fixed = bill(startDate: date(2025, 1, 15), amountMinor: 1_299)
        let floating = bill(startDate: date(2025, 1, 15), amountMinor: nil)

        XCTAssertFalse(fixed.needsAmountInput)
        XCTAssertTrue(floating.needsAmountInput)
        XCTAssertNil(floating.amountMinor, "A floating bill must stay blank rather than reuse a prior amount")
    }

    func testRecurringBillCodableRoundTripPreservesTheTemplate() throws {
        let template = bill(
            startDate: date(2025, 1, 31),
            schedule: .monthly(every: 12, anchorDay: 31),
            amountMinor: nil,
            endDate: date(2030, 1, 31),
            lastGeneratedOccurrence: date(2026, 1, 31)
        )

        let decoded = try JSONDecoder().decode(
            RecurringBill.self,
            from: JSONEncoder().encode(template)
        )

        XCTAssertEqual(decoded, template)
    }

    func testInvalidMonthlyScheduleValuesReturnNoOccurrences() {
        let start = date(2025, 1, 15)
        let invalidEvery = bill(
            startDate: start,
            schedule: .monthly(every: 0, anchorDay: 15)
        )
        let invalidAnchor = bill(
            startDate: start,
            schedule: .monthly(every: 1, anchorDay: 32)
        )

        XCTAssertTrue(RecurringBillScheduler.occurrences(
            of: invalidEvery,
            upTo: date(2025, 12, 31),
            calendar: pacificCalendar
        ).isEmpty)
        XCTAssertTrue(RecurringBillScheduler.occurrences(
            of: invalidAnchor,
            upTo: date(2025, 12, 31),
            calendar: pacificCalendar
        ).isEmpty)
    }
}
