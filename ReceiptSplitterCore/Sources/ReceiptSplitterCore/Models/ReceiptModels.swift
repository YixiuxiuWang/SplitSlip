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
    public var category: ReceiptCategory?

    public init(id: UUID, merchantName: String, date: Date, currency: Currency, payerPersonId: UUID, source: ReceiptSource, rawTotalMinor: Int, taxMinor: Int, tipMinor: Int, discountMinor: Int, rawOCRLayout: OCRLayout?, createdAt: Date, updatedAt: Date, category: ReceiptCategory? = nil) {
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
        self.category = category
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
