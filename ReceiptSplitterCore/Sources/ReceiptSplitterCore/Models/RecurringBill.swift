import Foundation

/// A calendar-based recurrence for a bill template.
///
/// `every` is measured from the month containing `RecurringBill.startDate`:
/// `1` is monthly, `3` is quarterly, and `12` is yearly. Valid schedules use
/// `every >= 1` and an `anchorDay` in `1...31`.
public enum RecurringSchedule: Codable, Hashable, Sendable {
    case monthly(every: Int, anchorDay: Int)
}

/// The stable fields used to create receipts for a recurring bill.
///
/// A non-`nil` `amountMinor` is a fixed amount. `nil` deliberately means the
/// amount is unknown for this occurrence and must be supplied by the user; it
/// must never be inferred from a previous receipt.
public struct RecurringBill: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var displayName: String
    public var currency: Currency
    public var payerPersonId: UUID
    public var category: ReceiptCategory?
    public var amountMinor: Int?
    public var schedule: RecurringSchedule
    public var startDate: Date
    public var endDate: Date?
    public var isPaused: Bool
    public var lastGeneratedOccurrence: Date?
    public var note: String?
    public var createdAt: Date

    public init(
        id: UUID,
        displayName: String,
        currency: Currency,
        payerPersonId: UUID,
        category: ReceiptCategory?,
        amountMinor: Int?,
        schedule: RecurringSchedule,
        startDate: Date,
        endDate: Date?,
        isPaused: Bool,
        lastGeneratedOccurrence: Date?,
        note: String?,
        createdAt: Date
    ) {
        self.id = id
        self.displayName = displayName
        self.currency = currency
        self.payerPersonId = payerPersonId
        self.category = category
        self.amountMinor = amountMinor
        self.schedule = schedule
        self.startDate = startDate
        self.endDate = endDate
        self.isPaused = isPaused
        self.lastGeneratedOccurrence = lastGeneratedOccurrence
        self.note = note
        self.createdAt = createdAt
    }

    /// Whether materialization must create a draft whose amount is still blank.
    public var needsAmountInput: Bool {
        amountMinor == nil
    }
}
