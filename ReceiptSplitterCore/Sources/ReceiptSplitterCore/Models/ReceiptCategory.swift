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

    /// 宽容解码：认不出的 rawValue 一律当 `.other`，绝不抛错。
    ///
    /// 这不是防御性编程洁癖。合成解码遇到未知 rawValue 会抛 `DecodingError`，而
    /// `Receipt` 是合成 `Codable`、账本又是整包 JSON 快照 + `try?` 读取——一个认不出
    /// 的分类字符串会让**整本账静默变成空账本**，然后被回写覆盖。以后新增分类、
    /// 或者用新版导出的备份在旧版里打开，都会踩到这条路径。
    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = ReceiptCategory(rawValue: rawValue) ?? .other
    }
}
