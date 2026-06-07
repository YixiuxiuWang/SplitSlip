import Foundation

public struct Money: Codable, Hashable, Sendable {
    public var minorUnits: Int
    public var currency: Currency

    public init(minorUnits: Int, currency: Currency) {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    public var displayString: String {
        let majorUnits = Double(minorUnits) / 100
        return "\(currency.symbol)\(String(format: "%.2f", majorUnits))"
    }

    public func adding(_ other: Money) throws -> Money {
        guard currency == other.currency else {
            throw MoneyError.currencyMismatch
        }

        return Money(minorUnits: minorUnits + other.minorUnits, currency: currency)
    }
}

public enum MoneyError: Error, Equatable, Sendable {
    case currencyMismatch
}
