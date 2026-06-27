import Foundation

/// Coarse spending category for a receipt. Optional on `Receipt`/`ParsedReceipt`
/// so older snapshots and backups (encoded before categories existed) decode as
/// `nil` and are treated as `.other` for reporting.
public enum ReceiptCategory: String, Codable, Sendable, CaseIterable {
    case dining
    case groceries
    case transport
    case entertainment
    case home
    case health
    case other
}
