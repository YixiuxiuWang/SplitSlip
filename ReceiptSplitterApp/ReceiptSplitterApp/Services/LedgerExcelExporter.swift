import Foundation
import ReceiptSplitterCore

enum LedgerExcelExporter {
    static func makeWorkbookData(from viewModel: LedgerViewModel) throws -> Data {
        let sheets = [
            receiptSummarySheet(from: viewModel),
            itemDetailSheet(from: viewModel),
            shareDetailSheet(from: viewModel),
            settlementSheet(from: viewModel),
            balanceSheet(from: viewModel)
        ]
        return XLSXWorkbookBuilder(sheets: sheets).data()
    }

    static func writeWorkbook(
        from viewModel: LedgerViewModel,
        to directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let fileURL = directory.appendingPathComponent(exportFileName())
        let data = try makeWorkbookData(from: viewModel)
        try data.write(to: fileURL, options: [.atomic])
        return fileURL
    }

    // MARK: - Per-person export

    /// A single member's outstanding ledger: what they owe me (or I owe them),
    /// broken down per receipt and per item, plus settlements between us.
    static func makePersonWorkbookData(from viewModel: LedgerViewModel, person: Person) throws -> Data {
        let entries = personReceiptEntries(from: viewModel, person: person)
        let sheets = [
            personSummarySheet(from: viewModel, person: person, entryCount: entries.count),
            personReceiptSheet(from: viewModel, person: person, entries: entries),
            personItemSheet(from: viewModel, person: person, entries: entries),
            personSettlementSheet(from: viewModel, person: person)
        ]
        return XLSXWorkbookBuilder(sheets: sheets).data()
    }

    static func writePersonWorkbook(
        from viewModel: LedgerViewModel,
        person: Person,
        to directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let fileURL = directory.appendingPathComponent(personExportFileName(for: person))
        let data = try makePersonWorkbookData(from: viewModel, person: person)
        try data.write(to: fileURL, options: [.atomic])
        return fileURL
    }

    private static func personReceiptEntries(
        from viewModel: LedgerViewModel,
        person: Person
    ) -> [(receipt: Receipt, breakdown: ReceiptBreakdownDisplay)] {
        viewModel.receipts
            .sorted(by: receiptSort)
            .compactMap { receipt in
                guard let breakdown = viewModel.receiptBreakdown(receiptId: receipt.id, person: person) else { return nil }
                return (receipt, breakdown)
            }
    }

    private static func personSummarySheet(from viewModel: LedgerViewModel, person: Person, entryCount: Int) -> XLSXSheet {
        let totals = viewModel.balances[person.id] ?? .zero
        let settlementCount = viewModel.settlements.filter { involves(person, $0, selfId: viewModel.selfPerson.id) }.count
        let rows: [[XLSXCell]] = [
            [.text("项目"), .text("金额")],
            [.text("成员"), .text(person.name)],
            [.text("USD 未结（正=对方欠我，负=我欠对方）"), .money(totals.usd)],
            [.text("RMB 未结（正=对方欠我，负=我欠对方）"), .money(totals.rmb)],
            [.text("涉及账单笔数"), .text("\(entryCount)")],
            [.text("结清记录笔数"), .text("\(settlementCount)")]
        ]
        return XLSXSheet(name: "汇总", rows: rows, columnWidths: [34, 14])
    }

    private static func personReceiptSheet(
        from viewModel: LedgerViewModel,
        person: Person,
        entries: [(receipt: Receipt, breakdown: ReceiptBreakdownDisplay)]
    ) -> XLSXSheet {
        let peopleById = peopleById(in: viewModel)
        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("商家"),
            .text("币种"),
            .text("付款人"),
            .text("商品小计"),
            .text("税费/小费/折扣分摊"),
            .text("本单净额"),
            .text("方向")
        ]]

        for entry in entries {
            let itemsSubtotal = entry.breakdown.lineItems.reduce(0) { $0 + $1.amountMinor }
            rows.append([
                .text(dateFormatter.string(from: entry.receipt.date)),
                .text(entry.receipt.merchantName),
                .text(entry.receipt.currency.rawValue),
                .text(peopleById[entry.receipt.payerPersonId]?.name ?? "未知"),
                .money(itemsSubtotal),
                .money(entry.breakdown.adjustmentMinor),
                .money(entry.breakdown.netMinor),
                .text(direction(for: entry.breakdown.netMinor, person: person))
            ])
        }

        return XLSXSheet(name: "账单", rows: rows, columnWidths: [13, 22, 9, 14, 12, 18, 12, 14])
    }

    /// Per-merchant breakdown of what this person owes: every item with its full
    /// price alongside this person's share, a subtotal per receipt, and a grand
    /// total per currency (USD/RMB are independent ledgers, so they never combine).
    private static func personItemSheet(
        from viewModel: LedgerViewModel,
        person: Person,
        entries: [(receipt: Receipt, breakdown: ReceiptBreakdownDisplay)]
    ) -> XLSXSheet {
        var fullPriceByItemId: [UUID: Int] = [:]
        for item in viewModel.receiptItems {
            fullPriceByItemId[item.id] = item.amountMinor
        }

        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("商家"),
            .text("项目"),
            .text("原价"),
            .text("\(person.name) 分摊"),
            .text("币种")
        ]]

        // Running total of this person's responsibility per currency, emitted as a
        // 总计 row per currency at the end (in first-seen order).
        var totalByCurrency: [Currency: Int] = [:]
        var currencyOrder: [Currency] = []

        for entry in entries {
            let currencyCode = entry.receipt.currency.rawValue
            for line in entry.breakdown.lineItems {
                let priceCell: XLSXCell = fullPriceByItemId[line.itemId].map { .money($0) } ?? .text("—")
                rows.append([
                    .text(dateFormatter.string(from: entry.receipt.date)),
                    .text(entry.receipt.merchantName),
                    .text(line.name),
                    priceCell,
                    .money(line.amountMinor),
                    .text(currencyCode)
                ])
            }
            if entry.breakdown.adjustmentMinor != 0 {
                rows.append([
                    .text(dateFormatter.string(from: entry.receipt.date)),
                    .text(entry.receipt.merchantName),
                    .text("税费/小费/折扣分摊"),
                    .text("—"),
                    .money(entry.breakdown.adjustmentMinor),
                    .text(currencyCode)
                ])
            }
            // Per-merchant (per-receipt) subtotal of what this person owes for the trip.
            rows.append([
                .text(""),
                .text("\(entry.receipt.merchantName) 小计"),
                .text(""),
                .text(""),
                .money(entry.breakdown.netMinor),
                .text(currencyCode)
            ])

            if totalByCurrency[entry.receipt.currency] == nil {
                currencyOrder.append(entry.receipt.currency)
            }
            totalByCurrency[entry.receipt.currency, default: 0] += entry.breakdown.netMinor
        }

        // Grand total per currency (matches the 汇总 sheet's 未结 when no settlements exist).
        for currency in currencyOrder {
            rows.append([
                .text(""),
                .text("总计 · \(currency.rawValue)"),
                .text(""),
                .text(""),
                .money(totalByCurrency[currency] ?? 0),
                .text(currency.rawValue)
            ])
        }

        return XLSXSheet(name: "项目明细", rows: rows, columnWidths: [13, 22, 26, 12, 14, 9])
    }

    private static func personSettlementSheet(from viewModel: LedgerViewModel, person: Person) -> XLSXSheet {
        let selfId = viewModel.selfPerson.id
        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("方向"),
            .text("金额"),
            .text("币种"),
            .text("备注")
        ]]

        for settlement in viewModel.settlements.sorted(by: { $0.date < $1.date }) where involves(person, settlement, selfId: selfId) {
            let direction = settlement.fromPersonId == person.id ? "\(person.name) 支付" : "我 支付"
            rows.append([
                .text(dateFormatter.string(from: settlement.date)),
                .text(direction),
                .money(settlement.amountMinor),
                .text(settlement.currency.rawValue),
                .text(settlement.note ?? "")
            ])
        }

        return XLSXSheet(name: "结清记录", rows: rows, columnWidths: [13, 16, 12, 9, 22])
    }

    private static func involves(_ person: Person, _ settlement: Settlement, selfId: UUID) -> Bool {
        (settlement.fromPersonId == person.id && settlement.toPersonId == selfId)
            || (settlement.fromPersonId == selfId && settlement.toPersonId == person.id)
    }

    private static func direction(for netMinor: Int, person: Person) -> String {
        if netMinor > 0 { return "\(person.name) 欠我" }
        if netMinor < 0 { return "我欠 \(person.name)" }
        return "—"
    }

    private static func personExportFileName(for person: Person) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let safeName = person.name.replacingOccurrences(of: "/", with: "-")
        return "SplitSlip-\(safeName)-\(formatter.string(from: .now)).xlsx"
    }

    private static func receiptSummarySheet(from viewModel: LedgerViewModel) -> XLSXSheet {
        let peopleById = peopleById(in: viewModel)
        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("商家"),
            .text("币种"),
            .text("付款人"),
            .text("商品小计"),
            .text("税费"),
            .text("小费/费用"),
            .text("优惠"),
            .text("总额"),
            .text("来源")
        ]]

        for receipt in viewModel.receipts.sorted(by: receiptSort) {
            let receiptItems = viewModel.receiptItems.filter { $0.receiptId == receipt.id }
            let itemSubtotal = receiptItems.reduce(0) { $0 + $1.amountMinor }
            rows.append([
                .text(dateFormatter.string(from: receipt.date)),
                .text(receipt.merchantName),
                .text(receipt.currency.rawValue),
                .text(peopleById[receipt.payerPersonId]?.name ?? "未知"),
                .money(itemSubtotal),
                .money(receipt.taxMinor),
                .money(receipt.tipMinor),
                .money(receipt.discountMinor),
                .money(receipt.rawTotalMinor),
                .text(sourceName(receipt.source))
            ])
        }

        return XLSXSheet(name: "账单汇总", rows: rows, columnWidths: [13, 22, 9, 14, 12, 10, 10, 10, 12, 10])
    }

    private static func itemDetailSheet(from viewModel: LedgerViewModel) -> XLSXSheet {
        var receiptsById: [UUID: Receipt] = [:]
        for receipt in viewModel.receipts {
            receiptsById[receipt.id] = receipt
        }

        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("商家"),
            .text("项目"),
            .text("原始文本"),
            .text("数量"),
            .text("金额"),
            .text("币种")
        ]]

        for item in sortedItems(viewModel.receiptItems, receiptsById: receiptsById) {
            guard let receipt = receiptsById[item.receiptId] else { continue }
            rows.append([
                .text(dateFormatter.string(from: receipt.date)),
                .text(receipt.merchantName),
                .text(item.name),
                .text(item.sourceLineReference ?? ""),
                .text(decimalFormatter.string(from: item.quantity as NSDecimalNumber) ?? "\(item.quantity)"),
                .money(item.amountMinor),
                .text(receipt.currency.rawValue)
            ])
        }

        return XLSXSheet(name: "项目明细", rows: rows, columnWidths: [13, 22, 24, 34, 10, 12, 9])
    }

    private static func shareDetailSheet(from viewModel: LedgerViewModel) -> XLSXSheet {
        let peopleById = peopleById(in: viewModel)
        var receiptsById: [UUID: Receipt] = [:]
        for receipt in viewModel.receipts {
            receiptsById[receipt.id] = receipt
        }
        var itemsById: [UUID: ReceiptItem] = [:]
        for item in viewModel.receiptItems {
            itemsById[item.id] = item
        }

        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("商家"),
            .text("项目"),
            .text("成员"),
            .text("分摊金额"),
            .text("币种"),
            .text("手动调整")
        ]]

        let shares = viewModel.itemShares.sorted { lhs, rhs in
            guard let lhsItem = itemsById[lhs.receiptItemId],
                  let rhsItem = itemsById[rhs.receiptItemId],
                  let lhsReceipt = receiptsById[lhsItem.receiptId],
                  let rhsReceipt = receiptsById[rhsItem.receiptId] else {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            if lhsReceipt.date != rhsReceipt.date {
                return lhsReceipt.date < rhsReceipt.date
            }
            if lhsItem.name != rhsItem.name {
                return lhsItem.name < rhsItem.name
            }
            return (peopleById[lhs.personId]?.name ?? "") < (peopleById[rhs.personId]?.name ?? "")
        }

        for share in shares {
            guard let item = itemsById[share.receiptItemId],
                  let receipt = receiptsById[item.receiptId] else { continue }
            rows.append([
                .text(dateFormatter.string(from: receipt.date)),
                .text(receipt.merchantName),
                .text(item.name),
                .text(peopleById[share.personId]?.name ?? "未知"),
                .money(share.amountMinor),
                .text(receipt.currency.rawValue),
                .text(share.isManualOverride ? "是" : "否")
            ])
        }

        return XLSXSheet(name: "分账明细", rows: rows, columnWidths: [13, 22, 24, 14, 12, 9, 10])
    }

    private static func settlementSheet(from viewModel: LedgerViewModel) -> XLSXSheet {
        let peopleById = peopleById(in: viewModel)
        var rows: [[XLSXCell]] = [[
            .text("日期"),
            .text("付款人"),
            .text("收款人"),
            .text("金额"),
            .text("币种"),
            .text("备注")
        ]]

        for settlement in viewModel.settlements.sorted(by: { $0.date < $1.date }) {
            rows.append([
                .text(dateFormatter.string(from: settlement.date)),
                .text(peopleById[settlement.fromPersonId]?.name ?? "未知"),
                .text(peopleById[settlement.toPersonId]?.name ?? "未知"),
                .money(settlement.amountMinor),
                .text(settlement.currency.rawValue),
                .text(settlement.note ?? "")
            ])
        }

        return XLSXSheet(name: "结算记录", rows: rows, columnWidths: [13, 16, 16, 12, 9, 22])
    }

    private static func balanceSheet(from viewModel: LedgerViewModel) -> XLSXSheet {
        var rows: [[XLSXCell]] = [[
            .text("成员"),
            .text("USD 未结"),
            .text("RMB 未结")
        ]]

        for person in viewModel.people.sorted(by: { $0.createdAt < $1.createdAt }) {
            let totals = viewModel.balances[person.id] ?? .zero
            rows.append([
                .text(person.name),
                .money(totals.usd),
                .money(totals.rmb)
            ])
        }

        return XLSXSheet(name: "成员余额", rows: rows, columnWidths: [18, 14, 14])
    }

    private static func peopleById(in viewModel: LedgerViewModel) -> [UUID: Person] {
        Dictionary(uniqueKeysWithValues: ([viewModel.selfPerson] + viewModel.people).map { ($0.id, $0) })
    }

    private static func sortedItems(_ items: [ReceiptItem], receiptsById: [UUID: Receipt]) -> [ReceiptItem] {
        items.sorted { lhs, rhs in
            guard let lhsReceipt = receiptsById[lhs.receiptId],
                  let rhsReceipt = receiptsById[rhs.receiptId] else {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            if lhsReceipt.date != rhsReceipt.date {
                return lhsReceipt.date < rhsReceipt.date
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func receiptSort(_ lhs: Receipt, _ rhs: Receipt) -> Bool {
        if lhs.date != rhs.date {
            return lhs.date < rhs.date
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func sourceName(_ source: ReceiptSource) -> String {
        switch source {
        case .photo:
            return "拍照"
        case .upload:
            return "上传"
        case .manual:
            return "手动"
        case .recurring:
            return "定期"
        }
    }

    private static func exportFileName() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "SplitSlip-账本-\(formatter.string(from: .now)).xlsx"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let decimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter
    }()
}

private struct XLSXSheet {
    let name: String
    let rows: [[XLSXCell]]
    let columnWidths: [Double]
}

private enum XLSXCell {
    case text(String)
    case money(Int)
}

private struct XLSXWorkbookBuilder {
    let sheets: [XLSXSheet]

    func data() -> Data {
        var archive = StoredZipArchive()
        archive.addFile(path: "[Content_Types].xml", contents: contentTypesXML)
        archive.addFile(path: "_rels/.rels", contents: rootRelationshipsXML)
        archive.addFile(path: "xl/workbook.xml", contents: workbookXML)
        archive.addFile(path: "xl/_rels/workbook.xml.rels", contents: workbookRelationshipsXML)
        archive.addFile(path: "xl/styles.xml", contents: stylesXML)

        for (index, sheet) in sheets.enumerated() {
            archive.addFile(path: "xl/worksheets/sheet\(index + 1).xml", contents: worksheetXML(for: sheet))
        }

        return archive.data()
    }

    private var contentTypesXML: String {
        var overrides = """
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        """
        for index in sheets.indices {
            overrides += "\n<Override PartName=\"/xl/worksheets/sheet\(index + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        \(overrides)
        </Types>
        """
    }

    private var rootRelationshipsXML: String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
    }

    private var workbookXML: String {
        let sheetNodes = sheets.enumerated().map { index, sheet in
            "<sheet name=\"\(xmlEscaped(sheet.name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
        }
        .joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets>
        \(sheetNodes)
        </sheets>
        </workbook>
        """
    }

    private var workbookRelationshipsXML: String {
        var relationships = sheets.indices.map { index in
            "<Relationship Id=\"rId\(index + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(index + 1).xml\"/>"
        }
        relationships.append("<Relationship Id=\"rId\(sheets.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>")
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(relationships.joined(separator: "\n"))
        </Relationships>
        """
    }

    private var stylesXML: String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.00"/></numFmts>
        <fonts count="2">
        <font><sz val="11"/><name val="Aptos"/></font>
        <font><b/><sz val="11"/><name val="Aptos"/></font>
        </fonts>
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="3">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        </cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }

    private func worksheetXML(for sheet: XLSXSheet) -> String {
        let rowsXML = sheet.rows.enumerated().map { rowIndex, cells in
            let rowNumber = rowIndex + 1
            let cellsXML = cells.enumerated().map { columnIndex, cell in
                cellXML(cell, reference: "\(columnName(columnIndex + 1))\(rowNumber)", isHeader: rowIndex == 0)
            }
            .joined()
            return "<row r=\"\(rowNumber)\">\(cellsXML)</row>"
        }
        .joined(separator: "\n")

        let columnsXML = sheet.columnWidths.enumerated().map { index, width in
            "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(width)\" customWidth=\"1\"/>"
        }
        .joined(separator: "\n")
        let columnBlock = columnsXML.isEmpty ? "" : "<cols>\n\(columnsXML)\n</cols>"
        let lastColumn = columnName(max(sheet.rows.map(\.count).max() ?? 1, 1))
        let lastRow = max(sheet.rows.count, 1)

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <dimension ref="A1:\(lastColumn)\(lastRow)"/>
        <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
        \(columnBlock)
        <sheetData>
        \(rowsXML)
        </sheetData>
        <autoFilter ref="A1:\(lastColumn)\(lastRow)"/>
        </worksheet>
        """
    }

    private func cellXML(_ cell: XLSXCell, reference: String, isHeader: Bool) -> String {
        switch cell {
        case let .text(value):
            return "<c r=\"\(reference)\" t=\"inlineStr\" s=\"\(isHeader ? 1 : 0)\"><is><t>\(xmlEscaped(value))</t></is></c>"
        case let .money(minorUnits):
            return "<c r=\"\(reference)\" s=\"\(isHeader ? 1 : 2)\"><v>\(moneyNumber(minorUnits))</v></c>"
        }
    }

    private func moneyNumber(_ minorUnits: Int) -> String {
        let sign = minorUnits < 0 ? "-" : ""
        let absoluteMinorUnits = abs(minorUnits)
        let majorUnits = absoluteMinorUnits / 100
        let minorRemainder = absoluteMinorUnits % 100
        return "\(sign)\(majorUnits).\(String(format: "%02d", minorRemainder))"
    }

    private func columnName(_ index: Int) -> String {
        var index = index
        var name = ""
        while index > 0 {
            let remainder = (index - 1) % 26
            name = String(UnicodeScalar(65 + remainder)!) + name
            index = (index - 1) / 26
        }
        return name
    }

    private func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

private struct StoredZipArchive {
    private struct Entry {
        let path: String
        let crc32: UInt32
        let size: UInt32
        let localHeaderOffset: UInt32
    }

    private var body = Data()
    private var entries: [Entry] = []

    mutating func addFile(path: String, contents: String) {
        let contentsData = Data(contents.utf8)
        let pathData = Data(path.utf8)
        let crc32 = CRC32.checksum(contentsData)
        let offset = UInt32(body.count)

        body.appendUInt32LE(0x04034B50)
        body.appendUInt16LE(20)
        body.appendUInt16LE(0)
        body.appendUInt16LE(0)
        body.appendUInt16LE(0)
        body.appendUInt16LE(0)
        body.appendUInt32LE(crc32)
        body.appendUInt32LE(UInt32(contentsData.count))
        body.appendUInt32LE(UInt32(contentsData.count))
        body.appendUInt16LE(UInt16(pathData.count))
        body.appendUInt16LE(0)
        body.append(pathData)
        body.append(contentsData)

        entries.append(Entry(path: path, crc32: crc32, size: UInt32(contentsData.count), localHeaderOffset: offset))
    }

    func data() -> Data {
        var output = body
        let centralDirectoryOffset = UInt32(output.count)

        for entry in entries {
            let pathData = Data(entry.path.utf8)
            output.appendUInt32LE(0x02014B50)
            output.appendUInt16LE(20)
            output.appendUInt16LE(20)
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt32LE(entry.crc32)
            output.appendUInt32LE(entry.size)
            output.appendUInt32LE(entry.size)
            output.appendUInt16LE(UInt16(pathData.count))
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt16LE(0)
            output.appendUInt32LE(0)
            output.appendUInt32LE(entry.localHeaderOffset)
            output.append(pathData)
        }

        let centralDirectorySize = UInt32(output.count) - centralDirectoryOffset
        output.appendUInt32LE(0x06054B50)
        output.appendUInt16LE(0)
        output.appendUInt16LE(0)
        output.appendUInt16LE(UInt16(entries.count))
        output.appendUInt16LE(UInt16(entries.count))
        output.appendUInt32LE(centralDirectorySize)
        output.appendUInt32LE(centralDirectoryOffset)
        output.appendUInt16LE(0)
        return output
    }
}

private enum CRC32 {
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 {
            if crc & 1 == 1 {
                crc = 0xEDB8_8320 ^ (crc >> 1)
            } else {
                crc >>= 1
            }
        }
        return crc
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        append(contentsOf: [
            UInt8(value & 0x00FF),
            UInt8((value & 0xFF00) >> 8)
        ])
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        append(contentsOf: [
            UInt8(value & 0x0000_00FF),
            UInt8((value & 0x0000_FF00) >> 8),
            UInt8((value & 0x00FF_0000) >> 16),
            UInt8((value & 0xFF00_0000) >> 24)
        ])
    }
}
