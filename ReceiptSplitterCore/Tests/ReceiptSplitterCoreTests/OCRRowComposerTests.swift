import XCTest
@testable import ReceiptSplitterCore

final class OCRRowComposerTests: XCTestCase {
    func testMergesSameRowSegmentsIntoOneLineInReadingOrder() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "E 9900000000 CA REDEMP VA", x: 0.05, y: 0.805, width: 0.5, height: 0.03),
            OCRLine(text: "0.60", x: 0.8, y: 0.8, width: 0.1, height: 0.03),
            OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.755, width: 0.5, height: 0.03),
            OCRLine(text: "5.49", x: 0.8, y: 0.75, width: 0.1, height: 0.03)
        ])

        XCTAssertEqual(rows, [
            "E 9900000000 CA REDEMP VA 0.60",
            "931484 KS WATER GAL 5.49"
        ])
    }

    func testKeepsSingleSegmentRowsAsIs() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "SUBTOTAL 152.90", x: 0.1, y: 0.4, width: 0.7, height: 0.03),
            OCRLine(text: "**** TOTAL 152.90", x: 0.1, y: 0.35, width: 0.7, height: 0.03)
        ])

        XCTAssertEqual(rows, ["SUBTOTAL 152.90", "**** TOTAL 152.90"])
    }

    func testDropsEmptySegmentsAndEmptyRows() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "  ", x: 0.05, y: 0.805, width: 0.1, height: 0.03),
            OCRLine(text: "MILK", x: 0.2, y: 0.8, width: 0.2, height: 0.03),
            OCRLine(text: "5.00", x: 0.8, y: 0.8, width: 0.1, height: 0.03),
            OCRLine(text: "   ", x: 0.1, y: 0.5, width: 0.1, height: 0.03)
        ])

        XCTAssertEqual(rows, ["MILK 5.00"])
    }

    func testDenseLongReceiptRowsStaySeparateWithAdaptiveTolerance() {
        // 长票一张照片 50+ 行，行距 ~0.012 与固定容差 0.02 同量级；
        // 自适应容差按字高缩小，相邻打印行不能被并成一行
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.500, width: 0.5, height: 0.010),
            OCRLine(text: "5.49", x: 0.8, y: 0.499, width: 0.1, height: 0.010),
            OCRLine(text: "9900000000 CA REDEMP VA", x: 0.05, y: 0.488, width: 0.5, height: 0.010),
            OCRLine(text: "0.60", x: 0.8, y: 0.487, width: 0.1, height: 0.010),
            OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.476, width: 0.5, height: 0.010),
            OCRLine(text: "5.49", x: 0.8, y: 0.475, width: 0.1, height: 0.010)
        ])

        XCTAssertEqual(rows, [
            "931484 KS WATER GAL 5.49",
            "9900000000 CA REDEMP VA 0.60",
            "931484 KS WATER GAL 5.49"
        ])
    }

    func testTiltedRowSegmentsWithPartialOverlapStillMerge() {
        // 纸面卷曲：同一打印行的名字和价格盒子上下错位约半个行高，
        // 但竖直区间仍有过半重叠，应判为同一行
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "E 521456 KS D-GRN TEA", x: 0.05, y: 0.500, width: 0.5, height: 0.010),
            OCRLine(text: "10.79", x: 0.8, y: 0.495, width: 0.1, height: 0.010),
            OCRLine(text: "6600000000 CA REDEMP VA", x: 0.05, y: 0.488, width: 0.5, height: 0.010),
            OCRLine(text: "1.75", x: 0.8, y: 0.484, width: 0.1, height: 0.010)
        ])

        XCTAssertEqual(rows, [
            "E 521456 KS D-GRN TEA 10.79",
            "6600000000 CA REDEMP VA 1.75"
        ])
    }

    func testStitchesOrphanAmountRowIntoNeighborMissingPrice() {
        // 倾斜太大时价格整行掉出：纯金额行应缝合回相邻缺价格的文字行
        let stitched = OCRRowComposer.stitchingOrphanAmounts(into: [
            "E 521456 KS D-GRN TEA",
            "10.79",
            "6600000000 CA REDEMP VA 1.75"
        ])
        XCTAssertEqual(stitched, [
            "E 521456 KS D-GRN TEA 10.79",
            "6600000000 CA REDEMP VA 1.75"
        ])

        let stitchedForward = OCRRowComposer.stitchingOrphanAmounts(into: [
            "931484 KS WATER GAL 5.49",
            "0.60",
            "9900000000 CA REDEMP VA"
        ])
        XCTAssertEqual(stitchedForward, [
            "931484 KS WATER GAL 5.49",
            "9900000000 CA REDEMP VA 0.60"
        ], "上一行已有价格时缝合到下一行")

        let untouched = OCRRowComposer.stitchingOrphanAmounts(into: [
            "SUBTOTAL 152.90",
            "152.90"
        ])
        XCTAssertEqual(untouched, ["SUBTOTAL 152.90", "152.90"], "两侧都不缺价格时保持原样")
    }

    /// 包装规格被拆行时（"25.39" 和 "OZ" 各成一行），单位必须跟着数字一起
    /// 缝回商品名。只缝数字会得到 "JAPAN NOODLE 25.39"，下游再也分不清那是
    /// 规格还是价格，规格守卫直接失效。
    func testStitchesSizeUnitBackTogetherWithItsNumber() {
        let stitched = OCRRowComposer.stitchingOrphanAmounts(into: [
            "JAPAN NOODLE",
            "25.39",
            "OZ"
        ])
        XCTAssertEqual(stitched, ["JAPAN NOODLE 25.39 OZ"], "规格单位应与数字一并缝回")
    }

    /// 单位行之外的普通后续行不受影响，缝合行为保持原样。
    func testOrphanAmountStitchingUnaffectedWhenNextRowIsNotAUnit() {
        let stitched = OCRRowComposer.stitchingOrphanAmounts(into: [
            "JAPAN NOODLE",
            "6.99",
            "SPINACH 1.29"
        ])
        XCTAssertEqual(stitched, ["JAPAN NOODLE 6.99", "SPINACH 1.29"])
    }

    func testDistinctRowsBeyondToleranceStaySeparate() {
        let rows = OCRRowComposer.composedRows(from: [
            OCRLine(text: "BLUEBERRIES", x: 0.05, y: 0.8, width: 0.4, height: 0.03),
            OCRLine(text: "7.89", x: 0.8, y: 0.79, width: 0.1, height: 0.03),
            OCRLine(text: "BLUEBERRIES", x: 0.05, y: 0.76, width: 0.4, height: 0.03),
            OCRLine(text: "7.89", x: 0.8, y: 0.75, width: 0.1, height: 0.03)
        ])

        XCTAssertEqual(rows, ["BLUEBERRIES 7.89", "BLUEBERRIES 7.89"], "重复商品行必须保持为两行，不能被合并")
    }

    // MARK: - 曲面票据的局部去倾斜

    func testLocalSlopeProjectionMergesAZeroSlopePrice() {
        let boxes = Self.curvedRow(prefix: "POS", centerY: 0.70, actualSlope: 0.025)
        let grouped = OCRRowComposer.groupedRows(from: boxes).map { $0.map(\.text) }
        XCTAssertEqual(grouped, [["POS CODE", "POS ITEM", "POS NAME", "9.99"]])
    }

    func testUsesIndependentLocalSlopesAboveAndBelowReceipt() {
        let boxes = Self.curvedRow(prefix: "UP", centerY: 0.70, actualSlope: 0.025)
            + Self.curvedRow(prefix: "DOWN", centerY: 0.30, actualSlope: -0.025)
        let grouped = OCRRowComposer.groupedRows(from: boxes).map { $0.map(\.text) }
        XCTAssertEqual(grouped, [
            ["UP CODE", "UP ITEM", "UP NAME", "9.99"],
            ["DOWN CODE", "DOWN ITEM", "DOWN NAME", "9.99"]
        ])
    }

    func testSparseSlopeEvidenceKeepsLegacyGrouping() {
        let grouped = OCRRowComposer.groupedRows(from: [
            OCRLine(text: "LEFT", x: 0.10, y: 0.50, width: 0.20, height: 0.02, slope: 0.02),
            OCRLine(text: "RIGHT", x: 0.60, y: 0.50, width: 0.20, height: 0.02, slope: 0.02),
            OCRLine(text: "OTHER", x: 0.10, y: 0.40, width: 0.20, height: 0.02, slope: 0)
        ]).map { $0.map(\.text) }
        XCTAssertEqual(grouped, [["LEFT", "RIGHT"], ["OTHER"]], "不足三个可靠样本时必须走旧几何")
    }

    func testCurvedCostcoRowsKeepEachPriceWithItsPrintedLine() {
        let rows = OCRRowComposer.composedRows(from: Self.costcoCurvedMerchandiseLines)
        let expected = [
            "E 931484 KS WATER GAL 5.49",
            "E 9900000000 CA REDEMP VA 0.60",
            "E 931484 KS WATER GAL 5.49",
            "E 9900000000 CA REDEMP VA 0.60",
            "E 1977708 CHEESE BREAD 17.99",
            "E 639956 HORIZON ORG. 14.69",
            "1696819 CAKE FLOSS 6.99",
            "2 @ 11.99",
            "E 1474179 VTY DANISH 23.98",
            "E 1911105 PIKE'S PLACE 19.99",
            "E 2074676 KOGI TERI 5.97",
            "E 1195303 KS MAC NUTS 15.69",
            "1068080 PASTURE EGGS 8.39",
            "7113 LYCHEE 7.99"
        ]
        XCTAssertEqual(rows, expected, "实际拼行：\n\(rows.joined(separator: "\n"))")
        let finalChargeTotal = rows
            .filter { $0 != "2 @ 11.99" }
            .compactMap(Self.trailingAmountMinor)
            .reduce(0, +)
        XCTAssertEqual(finalChargeTotal, 13_386, "数量副行 11.99 不能与扩展价 23.98 重复累计")
    }

    // MARK: - 倾斜带来的虚高

    /// 斜着的词，识别器给的是轴对齐外接矩形，它上下各比字本身多撑开
    /// `词宽 × |斜率| / 2`。相邻两行本来只差 0.0003 的间隙，被这一截虚高一填，
    /// 就凭空重叠出 45% 以上，判成同一行。
    ///
    /// 行距 0.0100、字高 0.0097 取自那张 99 Ranch 小票的实测；斜率 0.036 是它
    /// 商品区的实测值。
    func testSlantInflatedBoxDoesNotSwallowTheNeighbouringRow() {
        let slope = 0.036
        let glyphHeight = 0.0097
        // 一个很宽的合并词框（整条商品名连价格），虚高才够把间隙填满
        let wideWidth = 0.30
        let inflation = slope * wideWidth

        let upper = OCRLine(text: "UPPER", x: 0.10, y: 0.7000, width: 0.06, height: glyphHeight)
        let lower = OCRLine(
            text: "LOWER WIDE ELEMENT",
            x: 0.10,
            y: 0.6900 - inflation / 2,
            width: wideWidth,
            height: glyphHeight + inflation,
            slope: slope
        )

        let rows = OCRRowComposer.composedRows(from: [upper, lower])

        XCTAssertEqual(rows, ["UPPER", "LOWER WIDE ELEMENT"], "两行不该被虚高粘成一行")
    }

    /// 同样的几何，如果按未扣虚高的外接矩形算，就会粘成一行——这条锁住上面那条
    /// 测的确实是虚高，而不是别的什么让它们分开了。
    func testSameGeometryWithoutSlopeInfoDoesMerge() {
        let slope = 0.036
        let glyphHeight = 0.0097
        let wideWidth = 0.30
        let inflation = slope * wideWidth

        let upper = OCRLine(text: "UPPER", x: 0.10, y: 0.7000, width: 0.06, height: glyphHeight)
        // slope 缺省为 0：拿到的就是没有角点信息的老数据
        let lower = OCRLine(
            text: "LOWER WIDE ELEMENT",
            x: 0.10,
            y: 0.6900 - inflation / 2,
            width: wideWidth,
            height: glyphHeight + inflation
        )

        XCTAssertEqual(OCRRowComposer.composedRows(from: [upper, lower]).count, 1)
    }

    /// 没有角点信息（slope 默认 0）时行为必须和以前一模一样。
    func testZeroSlopeKeepsLegacyBehaviour() {
        let withoutSlope = OCRRowComposer.composedRows(from: [
            OCRLine(text: "NAME", x: 0.05, y: 0.80, width: 0.3, height: 0.02),
            OCRLine(text: "1.00", x: 0.80, y: 0.80, width: 0.1, height: 0.02)
        ])
        XCTAssertEqual(withoutSlope, ["NAME 1.00"])

        let line = OCRLine(text: "X", x: 0, y: 0, width: 0.1, height: 0.02)
        XCTAssertEqual(line.slope, 0)
        XCTAssertEqual(line.tightHeight, 0.02, accuracy: 1e-9)
        XCTAssertEqual(line.tightLow, 0, accuracy: 1e-9)
        XCTAssertEqual(line.tightHigh, 0.02, accuracy: 1e-9)
    }

    func testTightHeightSubtractsSlantInflationWithAFloor() {
        let normal = OCRLine(text: "X", x: 0, y: 0.5, width: 0.05, height: 0.0118, slope: 0.036)
        let inflation = 0.036 * 0.05
        XCTAssertEqual(normal.tightHeight, 0.0118 - inflation, accuracy: 1e-9)
        XCTAssertEqual(normal.tightLow, 0.5 + inflation / 2, accuracy: 1e-9)

        // 极端斜率不该把高度打到 0 或负数
        let extreme = OCRLine(text: "X", x: 0, y: 0, width: 0.5, height: 0.01, slope: 0.9)
        XCTAssertEqual(extreme.tightHeight, 0.01 * 0.35, accuracy: 1e-9)
        XCTAssertTrue(extreme.tightHeight > 0)
    }

    /// 老快照里的 rawOCRLayout 没有 slope 字段，必须照样解码。
    func testDecodesLegacyLayoutWithoutSlopeField() throws {
        let json = #"{"lines":[{"text":"MILK","x":0.1,"y":0.5,"width":0.2,"height":0.02}]}"#
        let layout = try JSONDecoder().decode(OCRLayout.self, from: Data(json.utf8))
        XCTAssertEqual(layout.lines.first?.slope, 0)
        XCTAssertEqual(layout.lines.first?.text, "MILK")
    }

    private static func curvedRow(prefix: String, centerY: Double, actualSlope: Double) -> [OCRLine] {
        [
            curvedBox(text: "\(prefix) CODE", x: 0.12, width: 0.16, centerY: centerY, actualSlope: actualSlope),
            curvedBox(text: "\(prefix) ITEM", x: 0.34, width: 0.18, centerY: centerY, actualSlope: actualSlope),
            curvedBox(text: "\(prefix) NAME", x: 0.56, width: 0.12, centerY: centerY, actualSlope: actualSlope),
            curvedBox(text: "9.99", x: 0.82, width: 0.10, centerY: centerY, actualSlope: actualSlope, reportedSlope: 0)
        ]
    }

    private static func curvedBox(text: String, x: Double, width: Double, centerY: Double, actualSlope: Double, reportedSlope: Double? = nil) -> OCRLine {
        let glyphHeight = 0.010
        let xCenter = x + width / 2
        let observedCenterY = centerY + actualSlope * (xCenter - 0.5)
        let frameHeight = glyphHeight + abs(actualSlope) * width
        return OCRLine(text: text, x: x, y: observedCenterY - frameHeight / 2, width: width, height: frameHeight, slope: reportedSlope ?? actualSlope)
    }

    private static func trailingAmountMinor(_ row: String) -> Int? {
        guard let token = row.split(separator: " ").last else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 2, let whole = Int(parts[0]), let fraction = Int(parts[1]) else { return nil }
        return whole * 100 + fraction
    }

    private static let costcoCurvedMerchandiseLines: [OCRLine] = [
        OCRLine(text: "931484", x: 0.20611440, y: 0.74433333, width: 0.14398422, height: 0.01733333, slope: 0.02277978),
        OCRLine(text: "KS", x: 0.37573964, y: 0.74800000, width: 0.04930966, height: 0.01533333, slope: 0.02277999),
        OCRLine(text: "WATER", x: 0.45069034, y: 0.74966667, width: 0.12524655, height: 0.01700000, slope: 0.02277986),
        OCRLine(text: "GAL", x: 0.60059172, y: 0.75300000, width: 0.07297830, height: 0.01600000, slope: 0.02277988),
        OCRLine(text: "5.49", x: 0.83136095, y: 0.75766667, width: 0.09664694, height: 0.01266667, slope: 0.00000000),
        OCRLine(text: "E", x: 0.06410256, y: 0.74133333, width: 0.02071006, height: 0.01366667, slope: 0.00397668),
        OCRLine(text: "CA", x: 0.37573964, y: 0.72866667, width: 0.05029586, height: 0.01566667, slope: 0.02183877),
        OCRLine(text: "REDEMP", x: 0.45069034, y: 0.73033333, width: 0.14792899, height: 0.01766667, slope: 0.02183874),
        OCRLine(text: "VA", x: 0.62623274, y: 0.73400000, width: 0.05128205, height: 0.01600000, slope: 0.02183861),
        OCRLine(text: "0.60", x: 0.83136095, y: 0.73800000, width: 0.09270217, height: 0.01500000, slope: 0.00530275),
        OCRLine(text: "E", x: 0.06410256, y: 0.72300000, width: 0.02465483, height: 0.01300000, slope: 0.02183904),
        OCRLine(text: "9900000000", x: 0.10946746, y: 0.72300000, width: 0.24161736, height: 0.01966667, slope: 0.02183878),
        OCRLine(text: "5.49", x: 0.83136095, y: 0.71866667, width: 0.09763314, height: 0.01400000, slope: 0.00000000),
        OCRLine(text: "931484", x: 0.20710059, y: 0.70500000, width: 0.14398422, height: 0.01766667, slope: 0.01790469),
        OCRLine(text: "KS", x: 0.37771203, y: 0.70933333, width: 0.04832347, height: 0.01433333, slope: 0.01790489),
        OCRLine(text: "WATER", x: 0.44970414, y: 0.71033333, width: 0.12623274, height: 0.01700000, slope: 0.01790474),
        OCRLine(text: "GAL", x: 0.60059172, y: 0.71400000, width: 0.06213018, height: 0.01500000, slope: 0.01790464),
        OCRLine(text: "E", x: 0.06706114, y: 0.70233333, width: 0.02268245, height: 0.01400000, slope: -0.00397715),
        OCRLine(text: "REDEMP", x: 0.45266272, y: 0.69033333, width: 0.14792899, height: 0.01666667, slope: 0.01991649),
        OCRLine(text: "VA", x: 0.62721893, y: 0.69400000, width: 0.04733728, height: 0.01533333, slope: 0.01991666),
        OCRLine(text: "0.60", x: 0.83136095, y: 0.69866667, width: 0.09763314, height: 0.01433333, slope: 0.00000000),
        OCRLine(text: "E", x: 0.07001972, y: 0.68333333, width: 0.02268245, height: 0.01366667, slope: 0.01991653),
        OCRLine(text: "9900000000", x: 0.11735700, y: 0.68400000, width: 0.23668639, height: 0.01800000, slope: 0.01991649),
        OCRLine(text: "CA", x: 0.37968442, y: 0.68900000, width: 0.04832347, height: 0.01466667, slope: 0.01991631),
        OCRLine(text: "17.99", x: 0.80867850, y: 0.67833333, width: 0.11932939, height: 0.01500000, slope: 0.00454810),
        OCRLine(text: "1977708", x: 0.19329389, y: 0.66700000, width: 0.16272189, height: 0.01666667, slope: 0.01864422),
        OCRLine(text: "CHEESE", x: 0.37771203, y: 0.67033333, width: 0.14891519, height: 0.01666667, slope: 0.01864413),
        OCRLine(text: "BREAD", x: 0.55128205, y: 0.67366667, width: 0.12327416, height: 0.01600000, slope: 0.01864423),
        OCRLine(text: "E", x: 0.07199211, y: 0.66433333, width: 0.02169625, height: 0.01333333, slope: -0.00397693),
        OCRLine(text: "ORG.", x: 0.57692308, y: 0.65333333, width: 0.08678501, height: 0.01566667, slope: 0.01775352),
        OCRLine(text: "14.69", x: 0.80769231, y: 0.65800000, width: 0.12031558, height: 0.01533333, slope: 0.01090168),
        OCRLine(text: "E", x: 0.07396450, y: 0.64533333, width: 0.01972387, height: 0.01266667, slope: -0.00397641),
        OCRLine(text: "639956", x: 0.21499014, y: 0.64700000, width: 0.14102564, height: 0.01600000, slope: 0.01775385),
        OCRLine(text: "HORIZON", x: 0.38165680, y: 0.65000000, width: 0.16962525, height: 0.01666667, slope: 0.01775376),
        OCRLine(text: "1696819", x: 0.19625247, y: 0.62833333, width: 0.16173570, height: 0.01566667, slope: 0.01482471),
        OCRLine(text: "CAKE", x: 0.38264300, y: 0.63100000, width: 0.09566075, height: 0.01500000, slope: 0.01482476),
        OCRLine(text: "FLOSS", x: 0.50295858, y: 0.63266667, width: 0.12228797, height: 0.01600000, slope: 0.01482481),
        OCRLine(text: "6.99", x: 0.82642998, y: 0.63800000, width: 0.09861933, height: 0.01566667, slope: 0.01388382),
        OCRLine(text: "2", x: 0.10157791, y: 0.60900000, width: 0.02071006, height: 0.01266667, slope: 0.00989573),
        OCRLine(text: "@", x: 0.14792899, y: 0.60900000, width: 0.02169625, height: 0.01333333, slope: 0.00989626),
        OCRLine(text: "11.99", x: 0.19822485, y: 0.60966667, width: 0.11242604, height: 0.01466667, slope: 0.00989664),
        OCRLine(text: "E", x: 0.08086785, y: 0.59100000, width: 0.01577909, height: 0.01133333, slope: 0.00000000),
        OCRLine(text: "1474179", x: 0.20019724, y: 0.59100000, width: 0.15877712, height: 0.01466667, slope: 0.01258490),
        OCRLine(text: "VTY", x: 0.38560158, y: 0.59366667, width: 0.06903353, height: 0.01366667, slope: 0.01258506),
        OCRLine(text: "DANISH", x: 0.48126233, y: 0.59466667, width: 0.14398422, height: 0.01500000, slope: 0.01258492),
        OCRLine(text: "23.98", x: 0.80078895, y: 0.59933333, width: 0.12031558, height: 0.01400000, slope: 0.00327775),
        OCRLine(text: "E", x: 0.08086785, y: 0.57300000, width: 0.01873767, height: 0.01166667, slope: -0.00397726),
        OCRLine(text: "1911105", x: 0.20118343, y: 0.57300000, width: 0.15779093, height: 0.01466667, slope: 0.01108446),
        OCRLine(text: "PIKE'S", x: 0.38560158, y: 0.57466667, width: 0.14201183, height: 0.01466667, slope: 0.01108450),
        OCRLine(text: "PLACE", x: 0.55325444, y: 0.57666667, width: 0.12130178, height: 0.01466667, slope: 0.01108437),
        OCRLine(text: "19.99", x: 0.80177515, y: 0.57833333, width: 0.11834320, height: 0.01766667, slope: -0.01783276),
        OCRLine(text: "E", x: 0.08185404, y: 0.55433333, width: 0.02071006, height: 0.01233333, slope: -0.00928282),
        OCRLine(text: "2074676", x: 0.19822485, y: 0.55466667, width: 0.16173570, height: 0.01500000, slope: 0.01050543),
        OCRLine(text: "KOGI", x: 0.38560158, y: 0.55633333, width: 0.09270217, height: 0.01400000, slope: 0.01050568),
        OCRLine(text: "TERI", x: 0.50591716, y: 0.55766667, width: 0.09270217, height: 0.01400000, slope: 0.01050568),
        OCRLine(text: "5.97", x: 0.82248521, y: 0.56233333, width: 0.09467456, height: 0.01400000, slope: 0.00397685),
        OCRLine(text: "E", x: 0.08284024, y: 0.53633333, width: 0.02071006, height: 0.01266667, slope: -0.00795502),
        OCRLine(text: "1195303", x: 0.20315582, y: 0.53700000, width: 0.15680473, height: 0.01366667, slope: 0.00809498),
        OCRLine(text: "KS", x: 0.38658777, y: 0.53833333, width: 0.04437870, height: 0.01300000, slope: 0.00809486),
        OCRLine(text: "MAC", x: 0.45759369, y: 0.53866667, width: 0.06903353, height: 0.01366667, slope: 0.00809461),
        OCRLine(text: "NUTS", x: 0.55325444, y: 0.53966667, width: 0.09368836, height: 0.01366667, slope: 0.00809494),
        OCRLine(text: "15.69", x: 0.80177515, y: 0.54233333, width: 0.11538462, height: 0.01433333, slope: 0.00661421),
        OCRLine(text: "1068080", x: 0.20315582, y: 0.51900000, width: 0.15779093, height: 0.01400000, slope: 0.00844584),
        OCRLine(text: "PASTURE", x: 0.38757396, y: 0.52033333, width: 0.16272189, height: 0.01433333, slope: 0.00844579),
        OCRLine(text: "EGGS", x: 0.57790927, y: 0.52166667, width: 0.09270217, height: 0.01366667, slope: 0.00844580),
        OCRLine(text: "8.39", x: 0.82248521, y: 0.52400000, width: 0.09368836, height: 0.01333333, slope: 0.00380668),
        OCRLine(text: "7113", x: 0.27120316, y: 0.50166667, width: 0.08974359, height: 0.01300000, slope: 0.00707944),
        OCRLine(text: "LYCHEE", x: 0.38757396, y: 0.50166667, width: 0.13905325, height: 0.01400000, slope: 0.00707937),
        OCRLine(text: "7.99", x: 0.82248521, y: 0.50500000, width: 0.09368836, height: 0.01366667, slope: 0.00460572)
    ]
}
