import Foundation

public struct Money: Codable, Hashable, Sendable {
    public var minorUnits: Int
    public var currency: Currency

    public init(minorUnits: Int, currency: Currency) {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    public var displayString: String {
        let sign = minorUnits < 0 ? "-" : ""
        let absoluteMinorUnits = minorUnits.magnitude
        let majorUnits = absoluteMinorUnits / 100
        let minorRemainder = absoluteMinorUnits % 100
        let minorString = minorRemainder < 10 ? "0\(minorRemainder)" : "\(minorRemainder)"
        return "\(sign)\(currency.symbol)\(majorUnits).\(minorString)"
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
