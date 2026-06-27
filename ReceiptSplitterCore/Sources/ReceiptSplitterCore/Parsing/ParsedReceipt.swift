import Foundation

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
    public var category: ReceiptCategory?

    public init(merchantName: String, dateISO8601: String, currency: Currency, items: [ParsedReceiptItem], taxMinor: Int, tipMinor: Int, discountMinor: Int, totalMinor: Int, unassignedAmountLines: [String], category: ReceiptCategory? = nil) {
        self.merchantName = merchantName
        self.dateISO8601 = dateISO8601
        self.currency = currency
        self.items = items
        self.taxMinor = taxMinor
        self.tipMinor = tipMinor
        self.discountMinor = discountMinor
        self.totalMinor = totalMinor
        self.unassignedAmountLines = unassignedAmountLines
        self.category = category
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
