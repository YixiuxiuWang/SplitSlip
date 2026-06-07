public enum Currency: String, Codable, CaseIterable, Sendable, Equatable {
    case usd = "USD"
    case rmb = "RMB"

    public var symbol: String {
        switch self {
        case .usd: "$"
        case .rmb: "¥"
        }
    }
}
