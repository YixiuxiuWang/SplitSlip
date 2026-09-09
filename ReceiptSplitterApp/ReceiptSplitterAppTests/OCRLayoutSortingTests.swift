import XCTest
@testable import ReceiptSplitterApp
import ImageIO
import ReceiptSplitterCore
import UIKit

final class OCRLayoutSortingTests: XCTestCase {
    func testLinesSortTopToBottomThenLeftToRight() {
        let lines = [
            OCRLine(text: "TOTAL 9.99", x: 0.7, y: 0.9, width: 0.2, height: 0.04),
            OCRLine(text: "MILK", x: 0.1, y: 0.8, width: 0.2, height: 0.04),
            OCRLine(text: "5.00", x: 0.8, y: 0.8, width: 0.1, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["TOTAL 9.99", "MILK", "5.00"])
    }

    func testSameVisualRowWithinToleranceSortsLeftToRight() {
        let lines = [
            OCRLine(text: "right", x: 0.7, y: 0.801, width: 0.2, height: 0.04),
            OCRLine(text: "left", x: 0.1, y: 0.819, width: 0.2, height: 0.04),
            OCRLine(text: "middle", x: 0.4, y: 0.81, width: 0.2, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["left", "middle", "right"])
    }

    func testExactCoordinateTiesPreserveOriginalOrder() {
        let lines = [
            OCRLine(text: "first", x: 0.4, y: 0.6, width: 0.2, height: 0.04),
            OCRLine(text: "second", x: 0.4, y: 0.6, width: 0.2, height: 0.04),
            OCRLine(text: "third", x: 0.4, y: 0.6, width: 0.2, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["first", "second", "third"])
    }

    func testStaggeredRowsAroundToleranceSortDeterministicallyTopToBottomByRow() {
        let lines = [
            OCRLine(text: "bottom", x: 0.1, y: 0.87, width: 0.2, height: 0.04),
            OCRLine(text: "top-right", x: 0.8, y: 0.9, width: 0.2, height: 0.04),
            OCRLine(text: "top-left", x: 0.5, y: 0.885, width: 0.2, height: 0.04)
        ]
        let sorted = OCRLayoutSorter.sorted(lines)
        XCTAssertEqual(sorted.map(\.text), ["top-left", "top-right", "bottom"])
    }

    func testImageOrientationMapsToCGImagePropertyOrientation() {
        XCTAssertEqual(UIImage.Orientation.up.cgImagePropertyOrientation, .up)
        XCTAssertEqual(UIImage.Orientation.upMirrored.cgImagePropertyOrientation, .upMirrored)
        XCTAssertEqual(UIImage.Orientation.down.cgImagePropertyOrientation, .down)
        XCTAssertEqual(UIImage.Orientation.downMirrored.cgImagePropertyOrientation, .downMirrored)
        XCTAssertEqual(UIImage.Orientation.left.cgImagePropertyOrientation, .left)
        XCTAssertEqual(UIImage.Orientation.leftMirrored.cgImagePropertyOrientation, .leftMirrored)
        XCTAssertEqual(UIImage.Orientation.right.cgImagePropertyOrientation, .right)
        XCTAssertEqual(UIImage.Orientation.rightMirrored.cgImagePropertyOrientation, .rightMirrored)
    }

    // MARK: - 几何自检

    /// 拿 99 Ranch #208 那张票的**真实词框**跑一遍几何自检，确认它算出来的数
    /// 和手工核对的一致：商品区那几行的行内漂移接近甚至超过一个行距，
    /// 票尾几行则基本水平。这是判断"透视矫正有没有生效"的那把尺子，
    /// 尺子本身错了后面全白搭。
    func testGeometrySelfCheckMeasuresRealReceiptDrift() throws {
        let layout = OCRLayout(lines: [
            OCRLine(text: "DELI", x: 0.31644, y: 0.73900, width: 0.02622, height: 0.00900),
            OCRLine(text: "F", x: 0.57156, y: 0.73700, width: 0.00578, height: 0.00933),
            OCRLine(text: "F", x: 0.50711, y: 0.73533, width: 0.00444, height: 0.00933),
            OCRLine(text: "$5.49", x: 0.52800, y: 0.73500, width: 0.03511, height: 0.01100),
            OCRLine(text: "FIVE", x: 0.47156, y: 0.73300, width: 0.02711, height: 0.01067),
            OCRLine(text: "ROLL", x: 0.43556, y: 0.73167, width: 0.02667, height: 0.01033),
            OCRLine(text: "TOFU", x: 0.40089, y: 0.73033, width: 0.02756, height: 0.01000),
            OCRLine(text: "SOY", x: 0.37244, y: 0.72933, width: 0.02044, height: 0.01000),
            OCRLine(text: "HAVISTA", x: 0.31600, y: 0.72733, width: 0.04844, height: 0.01100),
            OCRLine(text: "$2.50", x: 0.40089, y: 0.71900, width: 0.03467, height: 0.01067),
            OCRLine(text: "Saved:", x: 0.35156, y: 0.71833, width: 0.03956, height: 0.01000),
            OCRLine(text: "You", x: 0.32356, y: 0.71733, width: 0.02000, height: 0.00967),
            OCRLine(text: "F", x: 0.57244, y: 0.71467, width: 0.00533, height: 0.00933),
            OCRLine(text: "$5.49", x: 0.52844, y: 0.71333, width: 0.03511, height: 0.01067),
            OCRLine(text: "RG", x: 0.48622, y: 0.71167, width: 0.02044, height: 0.00967),
            OCRLine(text: "SLICES", x: 0.43689, y: 0.71000, width: 0.04133, height: 0.01033),
            OCRLine(text: "TOFU", x: 0.40178, y: 0.70867, width: 0.02711, height: 0.01167),
            OCRLine(text: "SOY", x: 0.37289, y: 0.70767, width: 0.02044, height: 0.00967),
            OCRLine(text: "HAVISTA", x: 0.31600, y: 0.70633, width: 0.04889, height: 0.01067),
            OCRLine(text: "$2.50", x: 0.40133, y: 0.69667, width: 0.03422, height: 0.01100),
            OCRLine(text: "You", x: 0.32356, y: 0.69633, width: 0.02000, height: 0.00900),
            OCRLine(text: "Saved:", x: 0.35200, y: 0.69633, width: 0.03956, height: 0.01033),
            OCRLine(text: "FROZEN", x: 0.31689, y: 0.68500, width: 0.04133, height: 0.00933),
            OCRLine(text: "F", x: 0.57378, y: 0.68133, width: 0.00622, height: 0.00900),
            OCRLine(text: "$6.99", x: 0.53022, y: 0.67900, width: 0.03556, height: 0.01133),
            OCRLine(text: "CRM", x: 0.49422, y: 0.67867, width: 0.02089, height: 0.00967),
            OCRLine(text: "CRM-CKSN", x: 0.43022, y: 0.67633, width: 0.05644, height: 0.01100),
            OCRLine(text: "ICE", x: 0.40267, y: 0.67533, width: 0.01956, height: 0.00967),
            OCRLine(text: "DAZS", x: 0.36622, y: 0.67467, width: 0.02800, height: 0.01000),
            OCRLine(text: "HAAGEN", x: 0.31600, y: 0.67367, width: 0.04222, height: 0.01033),
            OCRLine(text: "MEAT", x: 0.31644, y: 0.66300, width: 0.02800, height: 0.00933),
            OCRLine(text: "F", x: 0.57467, y: 0.65900, width: 0.00533, height: 0.00900),
            OCRLine(text: "$9.63", x: 0.53111, y: 0.65700, width: 0.03467, height: 0.01067),
            OCRLine(text: "ROAST-BONE", x: 0.44533, y: 0.65467, width: 0.06889, height: 0.01133),
            OCRLine(text: "LOIN", x: 0.41022, y: 0.65400, width: 0.02667, height: 0.00933),
            OCRLine(text: "PORK", x: 0.37378, y: 0.65300, width: 0.02711, height: 0.00967),
            OCRLine(text: "NATURAL", x: 0.31156, y: 0.65133, width: 0.05244, height: 0.01267),
            OCRLine(text: "$4.65", x: 0.40267, y: 0.64200, width: 0.03467, height: 0.01067),
            OCRLine(text: "Saved:", x: 0.35244, y: 0.64133, width: 0.04044, height: 0.01067),
            OCRLine(text: "You", x: 0.32400, y: 0.64100, width: 0.02044, height: 0.00933),
            OCRLine(text: "F", x: 0.57556, y: 0.63667, width: 0.00533, height: 0.00900),
            OCRLine(text: "$28.27", x: 0.52444, y: 0.63467, width: 0.04222, height: 0.01100),
            OCRLine(text: "SHANK", x: 0.40311, y: 0.63167, width: 0.03244, height: 0.01000),
            OCRLine(text: "BANANA", x: 0.35289, y: 0.63067, width: 0.04178, height: 0.01000),
            OCRLine(text: "BEEF", x: 0.31644, y: 0.63033, width: 0.02800, height: 0.00967),
            OCRLine(text: "F", x: 0.57600, y: 0.62533, width: 0.00533, height: 0.00900),
            OCRLine(text: "$35.40", x: 0.52489, y: 0.62300, width: 0.04267, height: 0.01133),
            OCRLine(text: "SHANK", x: 0.40311, y: 0.62067, width: 0.03333, height: 0.00933),
            OCRLine(text: "BEEF", x: 0.31689, y: 0.61967, width: 0.02667, height: 0.00867),
            OCRLine(text: "BANANA", x: 0.35289, y: 0.61967, width: 0.04178, height: 0.00967),
            OCRLine(text: "PROMOTION", x: 0.31689, y: 0.60867, width: 0.06400, height: 0.00933),
            OCRLine(text: "us", x: 0.51911, y: 0.04433, width: 0.01422, height: 0.00500),
            OCRLine(text: "for", x: 0.44267, y: 0.04367, width: 0.01600, height: 0.00767),
            OCRLine(text: "Thank", x: 0.36933, y: 0.04333, width: 0.04089, height: 0.00800),
            OCRLine(text: "improvel", x: 0.53822, y: 0.04300, width: 0.05733, height: 0.00967),
            OCRLine(text: "helpiny", x: 0.46533, y: 0.04233, width: 0.04933, height: 0.00933),
            OCRLine(text: "you", x: 0.41467, y: 0.04200, width: 0.02267, height: 0.00667),
            OCRLine(text: "for", x: 0.49556, y: 0.02967, width: 0.02222, height: 0.00933),
            OCRLine(text: "returns", x: 0.52889, y: 0.02933, width: 0.05333, height: 0.00933),
            OCRLine(text: "Please", x: 0.32800, y: 0.02833, width: 0.04667, height: 0.01033),
            OCRLine(text: "keep", x: 0.38356, y: 0.02833, width: 0.03067, height: 0.01067),
            OCRLine(text: "receipts", x: 0.42489, y: 0.02833, width: 0.06133, height: 0.01000),
            OCRLine(text: "within", x: 0.59156, y: 0.02833, width: 0.04711, height: 0.01100),
            OCRLine(text: "Returns", x: 0.40178, y: 0.01967, width: 0.05422, height: 0.00867),
            OCRLine(text: "accepted", x: 0.52933, y: 0.01833, width: 0.06267, height: 0.01000),
            OCRLine(text: "30", x: 0.32133, y: 0.01800, width: 0.02578, height: 0.01033),
            OCRLine(text: "days.", x: 0.35067, y: 0.01800, width: 0.04133, height: 0.01033),
            OCRLine(text: "are", x: 0.46444, y: 0.01800, width: 0.02356, height: 0.01033),
            OCRLine(text: "not", x: 0.49778, y: 0.01800, width: 0.02044, height: 0.00933),
            OCRLine(text: "for", x: 0.60178, y: 0.01800, width: 0.02178, height: 0.01033),
            OCRLine(text: "or", x: 0.55333, y: 0.01033, width: 0.01467, height: 0.00833),
            OCRLine(text: "alcoholic", x: 0.31289, y: 0.00967, width: 0.07378, height: 0.00900),
            OCRLine(text: "beverages,", x: 0.39200, y: 0.00967, width: 0.08044, height: 0.00900),
            OCRLine(text: "tobacco,", x: 0.47867, y: 0.00933, width: 0.06356, height: 0.00900),
            OCRLine(text: "specific", x: 0.57733, y: 0.00933, width: 0.06267, height: 0.00900),
            OCRLine(text: "merchandise", x: 0.32533, y: 0.00167, width: 0.08533, height: 0.00833),
            OCRLine(text: "categories.", x: 0.42000, y: 0.00167, width: 0.08267, height: 0.00833),
            OCRLine(text: "Clearance", x: 0.51200, y: 0.00167, width: 0.07200, height: 0.00833),
            OCRLine(text: "1tem", x: 0.59467, y: 0.00167, width: 0.02889, height: 0.00733),
        ])

        let report = OCRLayoutDebugDump.geometrySelfCheck(for: layout)

        XCTAssertTrue(report.contains("⚠️"), "这张票的漂移远超半个行距，必须报警。实际：\n\(report)")
        XCTAssertTrue(report.contains("行内漂移"), report)

        // 报告里每行末尾是"漂移=NNN% 行距"，把最大值抠出来核对量级
        let percents = report
            .components(separatedBy: "漂移=")
            .dropFirst()
            .compactMap { Int($0.prefix(while: { $0 != "%" }).trimmingCharacters(in: .whitespaces)) }
        let worst = try XCTUnwrap(percents.max())
        // 这个数是下界：自检按分组后的行量，而分组本身已经被倾斜带偏，漂移被摊薄。
        // 同一批词框按真实打印行手工核对是 121% 行距，这里只量到 60% 出头——
        // 报警照样会响，这就够用了。
        XCTAssertGreaterThan(worst, 50, "商品区漂移远超半个行距，报告里应该看得到")
        XCTAssertTrue(report.contains("是下界"), "必须写明这是下界，免得以后误信这个数")
    }

    /// 同一批词框，把倾斜按行"拉平"（模拟透视矫正生效）之后，自检必须转成通过。
    func testGeometrySelfCheckPassesOnceRowsAreLevelled() {
        let tilted = OCRLayout(lines: [
            OCRLine(text: "DELI", x: 0.31644, y: 0.73900, width: 0.02622, height: 0.00900),
            OCRLine(text: "F", x: 0.57156, y: 0.73700, width: 0.00578, height: 0.00933),
            OCRLine(text: "F", x: 0.50711, y: 0.73533, width: 0.00444, height: 0.00933),
            OCRLine(text: "$5.49", x: 0.52800, y: 0.73500, width: 0.03511, height: 0.01100),
            OCRLine(text: "FIVE", x: 0.47156, y: 0.73300, width: 0.02711, height: 0.01067),
            OCRLine(text: "ROLL", x: 0.43556, y: 0.73167, width: 0.02667, height: 0.01033),
            OCRLine(text: "TOFU", x: 0.40089, y: 0.73033, width: 0.02756, height: 0.01000),
            OCRLine(text: "SOY", x: 0.37244, y: 0.72933, width: 0.02044, height: 0.01000),
            OCRLine(text: "HAVISTA", x: 0.31600, y: 0.72733, width: 0.04844, height: 0.01100),
            OCRLine(text: "$2.50", x: 0.40089, y: 0.71900, width: 0.03467, height: 0.01067),
            OCRLine(text: "Saved:", x: 0.35156, y: 0.71833, width: 0.03956, height: 0.01000),
            OCRLine(text: "You", x: 0.32356, y: 0.71733, width: 0.02000, height: 0.00967),
            OCRLine(text: "F", x: 0.57244, y: 0.71467, width: 0.00533, height: 0.00933),
            OCRLine(text: "$5.49", x: 0.52844, y: 0.71333, width: 0.03511, height: 0.01067),
            OCRLine(text: "RG", x: 0.48622, y: 0.71167, width: 0.02044, height: 0.00967),
            OCRLine(text: "SLICES", x: 0.43689, y: 0.71000, width: 0.04133, height: 0.01033),
            OCRLine(text: "TOFU", x: 0.40178, y: 0.70867, width: 0.02711, height: 0.01167),
            OCRLine(text: "SOY", x: 0.37289, y: 0.70767, width: 0.02044, height: 0.00967),
            OCRLine(text: "HAVISTA", x: 0.31600, y: 0.70633, width: 0.04889, height: 0.01067),
            OCRLine(text: "$2.50", x: 0.40133, y: 0.69667, width: 0.03422, height: 0.01100),
            OCRLine(text: "You", x: 0.32356, y: 0.69633, width: 0.02000, height: 0.00900),
            OCRLine(text: "Saved:", x: 0.35200, y: 0.69633, width: 0.03956, height: 0.01033),
            OCRLine(text: "FROZEN", x: 0.31689, y: 0.68500, width: 0.04133, height: 0.00933),
            OCRLine(text: "F", x: 0.57378, y: 0.68133, width: 0.00622, height: 0.00900),
            OCRLine(text: "$6.99", x: 0.53022, y: 0.67900, width: 0.03556, height: 0.01133),
            OCRLine(text: "CRM", x: 0.49422, y: 0.67867, width: 0.02089, height: 0.00967),
            OCRLine(text: "CRM-CKSN", x: 0.43022, y: 0.67633, width: 0.05644, height: 0.01100),
            OCRLine(text: "ICE", x: 0.40267, y: 0.67533, width: 0.01956, height: 0.00967),
            OCRLine(text: "DAZS", x: 0.36622, y: 0.67467, width: 0.02800, height: 0.01000),
            OCRLine(text: "HAAGEN", x: 0.31600, y: 0.67367, width: 0.04222, height: 0.01033),
            OCRLine(text: "MEAT", x: 0.31644, y: 0.66300, width: 0.02800, height: 0.00933),
            OCRLine(text: "F", x: 0.57467, y: 0.65900, width: 0.00533, height: 0.00900),
            OCRLine(text: "$9.63", x: 0.53111, y: 0.65700, width: 0.03467, height: 0.01067),
            OCRLine(text: "ROAST-BONE", x: 0.44533, y: 0.65467, width: 0.06889, height: 0.01133),
            OCRLine(text: "LOIN", x: 0.41022, y: 0.65400, width: 0.02667, height: 0.00933),
            OCRLine(text: "PORK", x: 0.37378, y: 0.65300, width: 0.02711, height: 0.00967),
            OCRLine(text: "NATURAL", x: 0.31156, y: 0.65133, width: 0.05244, height: 0.01267),
            OCRLine(text: "$4.65", x: 0.40267, y: 0.64200, width: 0.03467, height: 0.01067),
            OCRLine(text: "Saved:", x: 0.35244, y: 0.64133, width: 0.04044, height: 0.01067),
            OCRLine(text: "You", x: 0.32400, y: 0.64100, width: 0.02044, height: 0.00933),
            OCRLine(text: "F", x: 0.57556, y: 0.63667, width: 0.00533, height: 0.00900),
            OCRLine(text: "$28.27", x: 0.52444, y: 0.63467, width: 0.04222, height: 0.01100),
            OCRLine(text: "SHANK", x: 0.40311, y: 0.63167, width: 0.03244, height: 0.01000),
            OCRLine(text: "BANANA", x: 0.35289, y: 0.63067, width: 0.04178, height: 0.01000),
            OCRLine(text: "BEEF", x: 0.31644, y: 0.63033, width: 0.02800, height: 0.00967),
            OCRLine(text: "F", x: 0.57600, y: 0.62533, width: 0.00533, height: 0.00900),
            OCRLine(text: "$35.40", x: 0.52489, y: 0.62300, width: 0.04267, height: 0.01133),
            OCRLine(text: "SHANK", x: 0.40311, y: 0.62067, width: 0.03333, height: 0.00933),
            OCRLine(text: "BEEF", x: 0.31689, y: 0.61967, width: 0.02667, height: 0.00867),
            OCRLine(text: "BANANA", x: 0.35289, y: 0.61967, width: 0.04178, height: 0.00967),
            OCRLine(text: "PROMOTION", x: 0.31689, y: 0.60867, width: 0.06400, height: 0.00933),
            OCRLine(text: "us", x: 0.51911, y: 0.04433, width: 0.01422, height: 0.00500),
            OCRLine(text: "for", x: 0.44267, y: 0.04367, width: 0.01600, height: 0.00767),
            OCRLine(text: "Thank", x: 0.36933, y: 0.04333, width: 0.04089, height: 0.00800),
            OCRLine(text: "improvel", x: 0.53822, y: 0.04300, width: 0.05733, height: 0.00967),
            OCRLine(text: "helpiny", x: 0.46533, y: 0.04233, width: 0.04933, height: 0.00933),
            OCRLine(text: "you", x: 0.41467, y: 0.04200, width: 0.02267, height: 0.00667),
            OCRLine(text: "for", x: 0.49556, y: 0.02967, width: 0.02222, height: 0.00933),
            OCRLine(text: "returns", x: 0.52889, y: 0.02933, width: 0.05333, height: 0.00933),
            OCRLine(text: "Please", x: 0.32800, y: 0.02833, width: 0.04667, height: 0.01033),
            OCRLine(text: "keep", x: 0.38356, y: 0.02833, width: 0.03067, height: 0.01067),
            OCRLine(text: "receipts", x: 0.42489, y: 0.02833, width: 0.06133, height: 0.01000),
            OCRLine(text: "within", x: 0.59156, y: 0.02833, width: 0.04711, height: 0.01100),
            OCRLine(text: "Returns", x: 0.40178, y: 0.01967, width: 0.05422, height: 0.00867),
            OCRLine(text: "accepted", x: 0.52933, y: 0.01833, width: 0.06267, height: 0.01000),
            OCRLine(text: "30", x: 0.32133, y: 0.01800, width: 0.02578, height: 0.01033),
            OCRLine(text: "days.", x: 0.35067, y: 0.01800, width: 0.04133, height: 0.01033),
            OCRLine(text: "are", x: 0.46444, y: 0.01800, width: 0.02356, height: 0.01033),
            OCRLine(text: "not", x: 0.49778, y: 0.01800, width: 0.02044, height: 0.00933),
            OCRLine(text: "for", x: 0.60178, y: 0.01800, width: 0.02178, height: 0.01033),
            OCRLine(text: "or", x: 0.55333, y: 0.01033, width: 0.01467, height: 0.00833),
            OCRLine(text: "alcoholic", x: 0.31289, y: 0.00967, width: 0.07378, height: 0.00900),
            OCRLine(text: "beverages,", x: 0.39200, y: 0.00967, width: 0.08044, height: 0.00900),
            OCRLine(text: "tobacco,", x: 0.47867, y: 0.00933, width: 0.06356, height: 0.00900),
            OCRLine(text: "specific", x: 0.57733, y: 0.00933, width: 0.06267, height: 0.00900),
            OCRLine(text: "merchandise", x: 0.32533, y: 0.00167, width: 0.08533, height: 0.00833),
            OCRLine(text: "categories.", x: 0.42000, y: 0.00167, width: 0.08267, height: 0.00833),
            OCRLine(text: "Clearance", x: 0.51200, y: 0.00167, width: 0.07200, height: 0.00833),
            OCRLine(text: "1tem", x: 0.59467, y: 0.00167, width: 0.02889, height: 0.00733),
        ])
        // 逐行减掉该行的最小二乘斜率，等价于矫正后的理想结果
        var levelled: [OCRLine] = []
        for row in OCRRowComposer.groupedRows(from: tilted.lines) {
            let xs = row.map { $0.x + $0.width / 2 }
            let ys = row.map { $0.y }
            let n = Double(xs.count)
            let mx = xs.reduce(0, +) / n
            let my = ys.reduce(0, +) / n
            let den = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
            let slope = den > 1e-9 ? zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / den : 0
            for (index, line) in row.enumerated() {
                levelled.append(OCRLine(
                    text: line.text,
                    x: line.x,
                    y: line.y - slope * (xs[index] - mx),
                    width: line.width,
                    height: line.height
                ))
            }
        }

        let report = OCRLayoutDebugDump.geometrySelfCheck(for: OCRLayout(lines: levelled))
        XCTAssertTrue(report.contains("✅"), "拉平之后自检该通过。实际：\n\(report)")
    }
}

final class OCRRecognitionScalePlannerTests: XCTestCase {
    func testAdaptiveActivationBoundaryIsStrictlyBelowOneThousandPixels() throws {
        let boundary = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_000, sourceHeight: 3_000)
        XCTAssertFalse(boundary.isAdaptive)
        XCTAssertEqual(boundary.primary.targetSize, OCRPixelSize(width: 1_000, height: 3_000))
        XCTAssertFalse(boundary.primary.shouldResample)

        let nearBoundary = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_000, sourceHeight: 2_990)
        XCTAssertFalse(nearBoundary.isAdaptive)
        XCTAssertFalse(nearBoundary.primary.shouldResample)
        XCTAssertEqual(nearBoundary.primary.targetSize, OCRPixelSize(width: 1_000, height: 2_990))

        let belowBoundary = try OCRRecognitionScalePlanner.plan(sourceWidth: 999, sourceHeight: 3_000)
        XCTAssertTrue(belowBoundary.isAdaptive)
        XCTAssertEqual(belowBoundary.primary.targetSize.shortEdge, 1_200)
    }

    func testGreatWallUsesAdaptiveShortEdgesAndInwardRounding() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        XCTAssertTrue(plan.isAdaptive)
        XCTAssertEqual(plan.decisions.map(\.minimumShortEdge), [1_200, 1_000, 1_400])
        XCTAssertEqual(try decision(.primary, in: plan).targetSize, OCRPixelSize(width: 1_200, height: 5_596))
        XCTAssertEqual(try decision(.repairLow, in: plan).targetSize, OCRPixelSize(width: 1_000, height: 4_663))
        XCTAssertEqual(try decision(.repairHigh, in: plan).targetSize, OCRPixelSize(width: 1_309, height: 6_108))
    }

    func testEveryAdaptiveTargetStaysAtOrBelowEightMillionPixels() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        for decision in plan.decisions {
            XCTAssertLessThanOrEqual(decision.targetSize.pixelCount, 8_000_000, "\(decision.role) exceeded the hard cap")
        }
        let high = try decision(.repairHigh, in: plan)
        XCTAssertTrue(high.wasPixelCapped)
        XCTAssertEqual(high.targetSize.pixelCount, 7_995_372)
        XCTAssertFalse(high.meetsMinimumShortEdge)
    }

    /// 非自适应的三个尺度现在**相对原图**取，不再钉在固定的 3000/2500/3500。
    ///
    /// 2026-09-08 换的。固定长边是为超长小票定的，而普通手机照片是 3:4、永远走这一支：
    /// 一张 4284×5712 被压成 2250×3000，小票只占画面三分之一宽，每字符从 37px 掉到
    /// 20px，淡墨的 `$` 就被读成 9 或 5。primary 现在拿满原图（86599cd 之前就是这么做的，
    /// 真机上跑过两周）。
    ///
    /// 另外两个仍必须**互不相同**：它们是金额读畸形时换尺度补跑、再由
    /// MultiScaleAmountMerger 合并用的。中途有一版让三个角色一律返回原图，
    /// 尺度塌成 1/3，等于把这套纠错废掉了——这条测试就是拦它的。
    func testNonAdaptiveScalesAnchorToTheSourceAndStayDistinct() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_841, sourceHeight: 5_452)
        XCTAssertFalse(plan.isAdaptive)

        let primary = try decision(.primary, in: plan).targetSize
        let high = try decision(.repairHigh, in: plan).targetSize
        let low = try decision(.repairLow, in: plan).targetSize

        XCTAssertEqual(primary, OCRPixelSize(width: 1_841, height: 5_452), "primary 应当拿满原图")
        XCTAssertEqual(high, OCRPixelSize(width: 1_380, height: 4_089))
        XCTAssertEqual(low, OCRPixelSize(width: 920, height: 2_726))
        XCTAssertEqual(Set([primary, high, low]).count, 3, "三个尺度塌成一个就没法补跑了")
        XCTAssertFalse(plan.decisions.contains { $0.wasPixelCapped })
    }

    func testRotatedSourceProducesRotatedTargets() throws {
        let portrait = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        let landscape = try OCRRecognitionScalePlanner.plan(sourceWidth: 6_385, sourceHeight: 1_369)
        for role in [OCRRecognitionScaleRole.primary, .repairLow, .repairHigh] {
            let portraitSize = try decision(role, in: portrait).targetSize
            let landscapeSize = try decision(role, in: landscape).targetSize
            XCTAssertEqual(landscapeSize.width, portraitSize.height)
            XCTAssertEqual(landscapeSize.height, portraitSize.width)
        }
    }

    func testPixelCapCannotBeBypassedByTwoPercentTolerance() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 999, sourceHeight: 8_100)
        let primary = plan.primary
        XCTAssertTrue(plan.isAdaptive)
        XCTAssertTrue(primary.wasPixelCapped)
        XCTAssertTrue(primary.shouldResample)
        XCTAssertNotEqual(primary.targetSize, plan.sourceSize)
        XCTAssertLessThanOrEqual(primary.targetSize.pixelCount, 8_000_000)
    }

    func testUncappedScaleWithinTwoPercentKeepsOriginalPixels() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 990, sourceHeight: 3_000)
        let low = try decision(.repairLow, in: plan)
        XCTAssertTrue(plan.isAdaptive)
        XCTAssertFalse(low.wasPixelCapped)
        XCTAssertFalse(low.shouldResample)
        XCTAssertEqual(low.targetSize, plan.sourceSize)
    }

    func testDuplicateCappedDimensionsAreRecognizedOnlyOnce() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_000, sourceHeight: 20_000)
        let repeated = OCRPixelSize(width: 632, height: 12_649)
        XCTAssertEqual(plan.decisions.map(\.targetSize), [repeated, repeated, repeated])
        XCTAssertEqual(plan.uniqueTargets.count, 1)
        XCTAssertEqual(plan.uniqueTargets.map(\.role), [.primary])
        XCTAssertTrue(plan.alternates.isEmpty)
    }

    func testDiagnosticNoteReportsTargetAdaptiveCapAndShortfall() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        let note = plan.diagnosticNote
        XCTAssertTrue(note.contains("primary=1200×5596"), note)
        XCTAssertTrue(note.contains("自适应=是"), note)
        XCTAssertTrue(note.contains("8MP上限=repair-high"), note)
        XCTAssertTrue(note.contains("唯一尺度=3/3"), note)
        XCTAssertTrue(note.contains("未达最低短边=repair-high"), note)
    }

    func testInvalidSourceDimensionsFailDeterministically() throws {
        XCTAssertThrowsError(try OCRRecognitionScalePlanner.plan(sourceWidth: 0, sourceHeight: 6_385)) { error in
            XCTAssertEqual(error as? OCRRecognitionScalePlanningError, .invalidSourceSize(width: 0, height: 6_385))
        }

        let extremeAspect = try OCRRecognitionScalePlanner.plan(sourceWidth: 1, sourceHeight: Int.max)
        XCTAssertTrue(extremeAspect.isAdaptive)
        for decision in extremeAspect.decisions {
            XCTAssertGreaterThan(decision.targetSize.width, 0)
            XCTAssertGreaterThan(decision.targetSize.height, 0)
            XCTAssertLessThanOrEqual(decision.targetSize.pixelCount, 8_000_000)
        }

        XCTAssertThrowsError(try OCRRecognitionScalePlanner.plan(sourceWidth: 3_100_000_000, sourceHeight: 10_000_000_000)) { error in
            XCTAssertEqual(
                error as? OCRRecognitionScalePlanningError,
                .invalidSourceSize(width: 3_100_000_000, height: 10_000_000_000)
            )
        }
    }

    fileprivate func decision(_ role: OCRRecognitionScaleRole, in plan: OCRRecognitionScalePlan) throws -> OCRRecognitionScaleDecision {
        try XCTUnwrap(plan.decisions.first { $0.role == role })
    }
}

extension OCRRecognitionScalePlannerTests {
    func testAdaptivePrimaryResizeFailureDoesNotUseOriginalImage() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)
        let primary = plan.primary
        let source = UIImage()

        XCTAssertFalse(primary.allowsOriginalFallback)
        XCTAssertThrowsError(
            try MLKitReceiptOCRService.recognitionImage(
                from: source,
                decision: primary,
                resampler: { _, _ in nil }
            )
        ) { error in
            XCTAssertEqual(
                error as? MLKitReceiptOCRError,
                .imageResamplingFailed(role: .primary, target: OCRPixelSize(width: 1_200, height: 5_596))
            )
        }
    }

    func testOrdinaryPrimaryResizeFailurePreservesLegacyFallback() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_841, sourceHeight: 5_452)
        let source = UIImage()

        XCTAssertTrue(plan.primary.allowsOriginalFallback)
        let image = try MLKitReceiptOCRService.recognitionImage(
            from: source,
            decision: plan.primary,
            resampler: { _, _ in nil }
        )
        XCTAssertTrue(image === source)
    }

    func testAlternateResizeFailureIsSkippedInsteadOfUsingOriginal() throws {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1_841, sourceHeight: 5_452)
        let repairLow = try decision(.repairLow, in: plan)
        let source = UIImage()

        XCTAssertFalse(repairLow.allowsOriginalFallback)
        let image = try? MLKitReceiptOCRService.recognitionImage(
            from: source,
            decision: repairLow,
            resampler: { _, _ in nil }
        )
        XCTAssertNil(image)
    }

    func testDefaultRendererProducesExactIntegerTargetDimensions() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 100, height: 400),
            format: format
        ).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 400))
        }
        let target = OCRPixelSize(width: 120, height: 480)
        let primary = OCRRecognitionScaleDecision(
            role: .primary,
            nominalLongEdge: 480,
            minimumShortEdge: 120,
            targetSize: target,
            wasPixelCapped: false,
            meetsMinimumShortEdge: true,
            shouldResample: true,
            allowsOriginalFallback: false
        )

        let image = try MLKitReceiptOCRService.recognitionImage(from: source, decision: primary)
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cgImage.width, 120)
        XCTAssertEqual(cgImage.height, 480)

        let store = ReceiptOCRDiagnosticsStore()
        XCTAssertNil(store.snapshot)
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            store.replace(
                with: ReceiptOCRDiagnostics(
                    didCorrectPerspective: index.isMultiple(of: 2),
                    correctedImage: source,
                    note: "run-\(index)"
                )
            )
            _ = store.snapshot
        }
        let diagnostics = try XCTUnwrap(store.snapshot)
        let correctedImage = try XCTUnwrap(diagnostics.correctedImage)
        XCTAssertTrue(correctedImage === source)
        XCTAssertTrue(diagnostics.note.hasPrefix("run-"))
    }
}

final class VisionReceiptCurrencyGlyphNormalizerTests: XCTestCase {
    func testRightColumnExactGlyphConfusionsChangeOnlyLeadingCharacter() {
        for (input, expected) in [("S0.05", "$0.05"), ("S2,25", "$2,25")] {
            let line = OCRLine(
                text: input,
                x: 0.612,
                y: 0.417,
                width: 0.0496,
                height: 0.018,
                slope: -0.031
            )

            let normalized = VisionReceiptCurrencyGlyphNormalizer.normalizing(line)

            XCTAssertEqual(normalized.text, expected)
            XCTAssertEqual(normalized.x, line.x)
            XCTAssertEqual(normalized.y, line.y)
            XCTAssertEqual(normalized.width, line.width)
            XCTAssertEqual(normalized.height, line.height)
            XCTAssertEqual(normalized.slope, line.slope)
        }
    }

    func testUnapprovedShapesAndColumnsRemainByteForByteUnchanged() {
        for text in [
            "$0.05", "SAVED", "S2.2", "S12.345", "S1234.56", "SABC", "s2.25",
            "-S0.05", "S-0.05", "S0.05 F"
        ] {
            let line = OCRLine(
                text: text,
                x: 0.61,
                y: 0.4,
                width: 0.08,
                height: 0.02,
                slope: 0.01
            )

            XCTAssertEqual(VisionReceiptCurrencyGlyphNormalizer.normalizing(line), line, text)
        }

        for x in [0.49, 0.5] {
            let line = OCRLine(
                text: "S2.25",
                x: x,
                y: 0.4,
                width: 0.08,
                height: 0.02,
                slope: 0.01
            )

            XCTAssertEqual(
                VisionReceiptCurrencyGlyphNormalizer.normalizing(line),
                line,
                "x=\(x)"
            )
        }
    }
}

final class VisionReceiptTilePlannerTests: XCTestCase {
    func testGreatWallPlanUsesExactAnchoredTilesAndFourMegapixelCap() throws {
        let plan = try VisionReceiptTilePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)

        XCTAssertEqual(plan.maximumTilePixels, 4_000_000)
        XCTAssertEqual(plan.tileHeight, 2_800)
        XCTAssertEqual(plan.overlap, 600)
        XCTAssertEqual(plan.stride, 2_200)
        XCTAssertEqual(plan.tiles.map(\.sourceY), [0, 2_200, 3_585])
        XCTAssertEqual(plan.tiles.map(\.height), [2_800, 2_800, 2_800])
        XCTAssertEqual(plan.tiles.map(\.ownershipStart), [0, 2_500, 4_292.5])
        XCTAssertEqual(plan.tiles.map(\.ownershipEnd), [2_500, 4_292.5, 6_385])
        XCTAssertEqual(plan.tiles.map(\.pixelCount), [3_833_200, 3_833_200, 3_833_200])
        XCTAssertTrue(plan.tiles.allSatisfy { $0.pixelCount <= Int64(plan.maximumTilePixels) })
        XCTAssertTrue(plan.diagnosticNote.contains("Apple Vision纵向重叠切片"), plan.diagnosticNote)
        XCTAssertTrue(plan.diagnosticNote.contains("切片=3"), plan.diagnosticNote)
        XCTAssertTrue(plan.diagnosticNote.contains("1369×2800"), plan.diagnosticNote)
        XCTAssertTrue(plan.diagnosticNote.contains("4MP上限"), plan.diagnosticNote)
        XCTAssertFalse(plan.diagnosticNote.contains("primary="), plan.diagnosticNote)
        XCTAssertFalse(plan.diagnosticNote.contains("8MP"), plan.diagnosticNote)
    }

    func testOwnershipIsSeamlessAndMidpointBelongsToFollowingTile() throws {
        let plan = try VisionReceiptTilePlanner.plan(sourceWidth: 1_369, sourceHeight: 6_385)

        for center in stride(from: 0.0, through: 6_385.0, by: 0.5) {
            XCTAssertEqual(
                plan.tiles.filter { $0.owns(globalTopCenter: center) }.count,
                1,
                "center \(center) must have exactly one owner"
            )
        }
        XCTAssertEqual(plan.ownerIndex(forGlobalTopCenter: 0), 0)
        XCTAssertEqual(plan.ownerIndex(forGlobalTopCenter: 2_499.999), 0)
        XCTAssertEqual(plan.ownerIndex(forGlobalTopCenter: 2_500), 1)
        XCTAssertEqual(plan.ownerIndex(forGlobalTopCenter: 4_292.499), 1)
        XCTAssertEqual(plan.ownerIndex(forGlobalTopCenter: 4_292.5), 2)
        XCTAssertEqual(plan.ownerIndex(forGlobalTopCenter: 6_385), 2)
        XCTAssertNil(plan.ownerIndex(forGlobalTopCenter: -0.001))
        XCTAssertNil(plan.ownerIndex(forGlobalTopCenter: 6_385.001))
    }

    func testSingleTileSmallHeightAndFinalAnchorEdges() throws {
        let small = try VisionReceiptTilePlanner.plan(sourceWidth: 1_369, sourceHeight: 500)
        XCTAssertEqual(small.tileHeight, 500)
        XCTAssertEqual(small.overlap, 125)
        XCTAssertEqual(small.stride, 375)
        XCTAssertEqual(small.tiles.map(\.sourceY), [0])
        XCTAssertEqual(small.ownerIndex(forGlobalTopCenter: 500), 0)

        let exactMaximumHeight = try VisionReceiptTilePlanner.plan(sourceWidth: 1_000, sourceHeight: 2_800)
        XCTAssertEqual(exactMaximumHeight.tiles.map(\.sourceY), [0])

        let onePixelLonger = try VisionReceiptTilePlanner.plan(sourceWidth: 1_000, sourceHeight: 2_801)
        XCTAssertEqual(onePixelLonger.tiles.map(\.sourceY), [0, 1])
        XCTAssertEqual(onePixelLonger.tiles.last?.sourceY, 1)

        let oneRowAtCap = try VisionReceiptTilePlanner.plan(sourceWidth: 4_000_000, sourceHeight: 1)
        XCTAssertEqual(oneRowAtCap.tileHeight, 1)
        XCTAssertEqual(oneRowAtCap.overlap, 0)
        XCTAssertEqual(oneRowAtCap.stride, 1)
        XCTAssertEqual(oneRowAtCap.tiles.map(\.pixelCount), [4_000_000])
    }

    func testInvalidAndImpossibleSourceSizesFailDiagnostically() {
        XCTAssertThrowsError(try VisionReceiptTilePlanner.plan(sourceWidth: 0, sourceHeight: 100)) { error in
            XCTAssertEqual(
                error as? VisionReceiptTilePlanningError,
                .invalidSourceSize(width: 0, height: 100)
            )
        }
        XCTAssertThrowsError(try VisionReceiptTilePlanner.plan(sourceWidth: 100, sourceHeight: -1)) { error in
            XCTAssertEqual(
                error as? VisionReceiptTilePlanningError,
                .invalidSourceSize(width: 100, height: -1)
            )
        }
        XCTAssertThrowsError(try VisionReceiptTilePlanner.plan(sourceWidth: 4_000_001, sourceHeight: 1)) { error in
            XCTAssertEqual(
                error as? VisionReceiptTilePlanningError,
                .sourceWidthExceedsPixelCap(width: 4_000_001, maximumTilePixels: 4_000_000)
            )
            XCTAssertTrue(error.localizedDescription.contains("4MP"), error.localizedDescription)
        }
    }
}

final class VisionReceiptTileGeometryTests: XCTestCase {
    func testBottomLeftCoordinatesAndBottomEdgeSlopeMapToWholeImage() {
        let mapper = VisionReceiptTileCoordinateMapper(
            sourceY: 200,
            tileHeight: 400,
            fullHeight: 1_000
        )
        let localBox = CGRect(x: 0.2, y: 0.25, width: 0.3, height: 0.1)

        let globalBox = mapper.globalBoundingBox(for: localBox)
        XCTAssertEqual(globalBox.minX, 0.2, accuracy: 1e-12)
        XCTAssertEqual(globalBox.minY, 0.5, accuracy: 1e-12)
        XCTAssertEqual(globalBox.width, 0.3, accuracy: 1e-12)
        XCTAssertEqual(globalBox.height, 0.04, accuracy: 1e-12)
        XCTAssertEqual(mapper.globalTopCenter(for: localBox), 480, accuracy: 1e-12)
        XCTAssertEqual(
            mapper.globalSlope(
                bottomLeft: CGPoint(x: 0.2, y: 0.25),
                bottomRight: CGPoint(x: 0.5, y: 0.4)
            ),
            0.2,
            accuracy: 1e-12
        )
    }

    func testFullBoxDistanceFromCropEdgePenalizesSeamClipping() {
        let mapper = VisionReceiptTileCoordinateMapper(
            sourceY: 2_200,
            tileHeight: 2_800,
            fullHeight: 6_385
        )
        let clippedAtTopEdge = CGRect(
            x: 0.1,
            y: 1 - CGFloat(2_360 - 2_200) / CGFloat(2_800),
            width: 0.8,
            height: CGFloat(2_360 - 2_200) / CGFloat(2_800)
        )
        let fullyContained = CGRect(
            x: 0.1,
            y: 1 - CGFloat(2_295 - 2_200) / CGFloat(2_800),
            width: 0.8,
            height: CGFloat(2_295 - 2_245) / CGFloat(2_800)
        )

        XCTAssertEqual(mapper.distanceFromCropEdge(for: clippedAtTopEdge), 0, accuracy: 1e-12)
        XCTAssertEqual(mapper.distanceFromCropEdge(for: fullyContained), 45, accuracy: 1e-12)
    }

    func testNonWhitespaceRangesDriveTrueTokenBoxes() {
        let text = " \tMILK  $1.50\n牛奶 "
        let ranges = VisionReceiptTokenization.nonWhitespaceRanges(in: text)
        XCTAssertEqual(ranges.map { String(text[$0]) }, ["MILK", "$1.50", "牛奶"])

        let mapper = VisionReceiptTileCoordinateMapper(sourceY: 0, tileHeight: 500, fullHeight: 1_000)
        let lineGeometry = VisionReceiptTextGeometry(
            boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.1),
            bottomLeft: CGPoint(x: 0.1, y: 0.2),
            bottomRight: CGPoint(x: 0.9, y: 0.2)
        )
        let tokenBoxes: [String: VisionReceiptTextGeometry] = [
            "MILK": VisionReceiptTextGeometry(
                boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.1),
                bottomLeft: CGPoint(x: 0.1, y: 0.2),
                bottomRight: CGPoint(x: 0.3, y: 0.2)
            ),
            "$1.50": VisionReceiptTextGeometry(
                boundingBox: CGRect(x: 0.65, y: 0.2, width: 0.2, height: 0.1),
                bottomLeft: CGPoint(x: 0.65, y: 0.2),
                bottomRight: CGPoint(x: 0.85, y: 0.2)
            ),
            "牛奶": VisionReceiptTextGeometry(
                boundingBox: CGRect(x: 0.35, y: 0.2, width: 0.15, height: 0.1),
                bottomLeft: CGPoint(x: 0.35, y: 0.2),
                bottomRight: CGPoint(x: 0.5, y: 0.2)
            )
        ]

        let lines = VisionReceiptTokenBuilder.lines(
            text: text,
            lineGeometry: lineGeometry,
            mapper: mapper,
            tokenGeometry: { tokenBoxes[String(text[$0])] }
        )
        XCTAssertEqual(lines.map(\.text), ["MILK", "$1.50", "牛奶"])
        XCTAssertEqual(lines.map(\.x), [0.1, 0.65, 0.35])
        XCTAssertEqual(lines.map(\.y), [0.6, 0.6, 0.6])
        XCTAssertEqual(lines.map(\.height), [0.05, 0.05, 0.05])
    }

    func testMissingTokenBoxPreservesTheEntireRecognizedLine() throws {
        let text = "MILK $1.50"
        let mapper = VisionReceiptTileCoordinateMapper(sourceY: 200, tileHeight: 400, fullHeight: 1_000)
        let lineGeometry = VisionReceiptTextGeometry(
            boundingBox: CGRect(x: 0.1, y: 0.25, width: 0.8, height: 0.1),
            bottomLeft: CGPoint(x: 0.1, y: 0.25),
            bottomRight: CGPoint(x: 0.9, y: 0.25)
        )

        let lines = VisionReceiptTokenBuilder.lines(
            text: text,
            lineGeometry: lineGeometry,
            mapper: mapper,
            tokenGeometry: { range in
                String(text[range]) == "MILK" ? lineGeometry : nil
            }
        )

        let line = try XCTUnwrap(lines.only)
        XCTAssertEqual(line.text, text)
        XCTAssertEqual(line.x, 0.1, accuracy: 1e-12)
        XCTAssertEqual(line.y, 0.5, accuracy: 1e-12)
        XCTAssertEqual(line.width, 0.8, accuracy: 1e-12)
        XCTAssertEqual(line.height, 0.04, accuracy: 1e-12)
    }
}

final class VisionReceiptLineDeduplicatorTests: XCTestCase {
    func testCrossTileDuplicateUsesDistanceFromCropEdgeNotTextOrValue() {
        let closer = candidate(tileIndex: 0, text: "$0.05", edgeDistance: 40)
        let farther = candidate(tileIndex: 1, text: "$8.77", edgeDistance: 120)

        let selected = VisionReceiptLineDeduplicator.selected(from: [closer, farther])

        XCTAssertEqual(selected.map(\.text), ["$8.77"])
    }

    func testFullBoxClearancePrefersContainedCrossTileDuplicateOverClippedOne() {
        let mapper = VisionReceiptTileCoordinateMapper(
            sourceY: 2_200,
            tileHeight: 2_800,
            fullHeight: 6_385
        )
        let clippedLocalBox = CGRect(
            x: 0.1,
            y: 1 - CGFloat(2_360 - 2_200) / CGFloat(2_800),
            width: 0.8,
            height: CGFloat(2_360 - 2_200) / CGFloat(2_800)
        )
        let containedLocalBox = CGRect(
            x: 0.1,
            y: 1 - CGFloat(2_295 - 2_200) / CGFloat(2_800),
            width: 0.8,
            height: CGFloat(2_295 - 2_245) / CGFloat(2_800)
        )
        let clippedGlobalBox = mapper.globalBoundingBox(for: clippedLocalBox)
        let containedGlobalBox = mapper.globalBoundingBox(for: containedLocalBox)
        let clipped = VisionReceiptLineCandidate(
            tileIndex: 0,
            text: "clipped",
            lineBox: clippedGlobalBox,
            distanceFromCropEdge: mapper.distanceFromCropEdge(for: clippedLocalBox),
            tokens: [
                OCRLine(
                    text: "clipped",
                    x: Double(clippedGlobalBox.minX),
                    y: Double(clippedGlobalBox.minY),
                    width: Double(clippedGlobalBox.width),
                    height: Double(clippedGlobalBox.height)
                )
            ]
        )
        let contained = VisionReceiptLineCandidate(
            tileIndex: 1,
            text: "contained",
            lineBox: containedGlobalBox,
            distanceFromCropEdge: mapper.distanceFromCropEdge(for: containedLocalBox),
            tokens: [
                OCRLine(
                    text: "contained",
                    x: Double(containedGlobalBox.minX),
                    y: Double(containedGlobalBox.minY),
                    width: Double(containedGlobalBox.width),
                    height: Double(containedGlobalBox.height)
                )
            ]
        )

        let selected = VisionReceiptLineDeduplicator.selected(from: [clipped, contained])

        XCTAssertEqual(selected.map(\.text), ["contained"])
    }

    func testCrossTileDistanceTieUsesSmallerTileIndex() {
        let laterTile = candidate(tileIndex: 2, text: "later", edgeDistance: 100)
        let earlierTile = candidate(tileIndex: 1, text: "earlier", edgeDistance: 100)

        let selected = VisionReceiptLineDeduplicator.selected(from: [laterTile, earlierTile])

        XCTAssertEqual(selected.map(\.text), ["earlier"])
    }

    func testSameTileOrLowOverlapCandidatesAreNeverSuppressed() {
        let first = candidate(tileIndex: 0, text: "first", edgeDistance: 10)
        let sameTile = candidate(tileIndex: 0, text: "same tile", edgeDistance: 100)
        let otherRow = VisionReceiptLineCandidate(
            tileIndex: 1,
            text: "other row",
            lineBox: CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.02),
            distanceFromCropEdge: 100,
            tokens: [OCRLine(text: "other row", x: 0.1, y: 0.4, width: 0.8, height: 0.02)]
        )

        let selected = VisionReceiptLineDeduplicator.selected(from: [first, sameTile, otherRow])

        XCTAssertEqual(Set(selected.map(\.text)), Set(["first", "same tile", "other row"]))
    }

    private func candidate(tileIndex: Int, text: String, edgeDistance: Double) -> VisionReceiptLineCandidate {
        VisionReceiptLineCandidate(
            tileIndex: tileIndex,
            text: text,
            lineBox: CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.02),
            distanceFromCropEdge: edgeDistance,
            tokens: [OCRLine(text: text, x: 0.1, y: 0.5, width: 0.8, height: 0.02)]
        )
    }
}

private extension Array {
    var only: Element? { count == 1 ? self[0] : nil }
}

final class UltraLongReceiptOCRBenchTests: XCTestCase {
    func testGreatWallPreparedImageRecoversPrintedAmounts() async throws {
        let image = try imageFromEnvironment("BENCH_GREATWALL_IMAGE")
        let service = MLKitReceiptOCRService()
        let layout = try await service.recognizePreparedReceipt(
            in: image,
            didCorrectPerspective: true,
            geometryNote: "bench使用已矫正图，跳过二次透视"
        )
        let bands: [AmountBand] = [
            AmountBand(name: "product-13.64", y: 0.812...0.830, expected: "13.64"),
            AmountBand(name: "product-3.99", y: 0.786...0.803, expected: "3.99"),
            AmountBand(name: "product-6.98", y: 0.749...0.765, expected: "6.98"),
            AmountBand(name: "product-1.50-1", y: 0.696...0.711, expected: "1.50"),
            AmountBand(name: "crv-0.05-1", y: 0.659...0.674, expected: "0.05"),
            AmountBand(name: "product-1.50-2", y: 0.633...0.647, expected: "1.50"),
            AmountBand(name: "crv-0.05-2", y: 0.597...0.610, expected: "0.05"),
            AmountBand(name: "product-1.50-3", y: 0.571...0.585, expected: "1.50"),
            AmountBand(name: "crv-0.05-3", y: 0.535...0.548, expected: "0.05"),
            AmountBand(name: "product-3.92", y: 0.513...0.527, expected: "3.92"),
            AmountBand(name: "crv-0.20", y: 0.465...0.478, expected: "0.20"),
            AmountBand(name: "product-16.01", y: 0.452...0.466, expected: "16.01"),
            AmountBand(name: "product-1.50-4", y: 0.415...0.429, expected: "1.50"),
            AmountBand(name: "crv-0.05-4", y: 0.379...0.393, expected: "0.05"),
            AmountBand(name: "product-2.25-1", y: 0.357...0.370, expected: "2.25"),
            AmountBand(name: "crv-0.05-5", y: 0.319...0.333, expected: "0.05"),
            AmountBand(name: "product-2.25-2", y: 0.297...0.311, expected: "2.25"),
            AmountBand(name: "crv-0.05-6", y: 0.259...0.273, expected: "0.05"),
            AmountBand(name: "product-1.98", y: 0.249...0.261, expected: "1.98"),
            AmountBand(name: "product-1.36", y: 0.213...0.226, expected: "1.36"),
            AmountBand(name: "subtotal", y: 0.164...0.174, expected: "58.88"),
            AmountBand(name: "tax", y: 0.153...0.163, expected: "0.77"),
            AmountBand(name: "total", y: 0.142...0.152, expected: "59.65")
        ]
        XCTAssertEqual(bands.count, 23)
        let rightColumn = layout.lines.filter { $0.x > 0.5 }
        for band in bands {
            assertExactlyOneAmount(in: band, lines: rightColumn)
        }

        let rightAmounts = canonicalAmounts(in: rightColumn)
        let forbidden = Set(["1.58", "8.05", "8.20", "8.77"])
        XCTAssertTrue(forbidden.isDisjoint(with: Set(rightAmounts)), "actual: \(rightAmounts)")

        let composedRows = OCRRowComposer.composedRows(from: layout.lines)
        let savedRows = composedRows.filter { row in
            let text = row.uppercased()
            return text.contains("YOU")
                && text.contains("SAVED")
                && canonicalAmounts(in: row) == ["6.99"]
        }
        XCTAssertEqual(
            savedRows.count,
            1,
            "actual rows: \(composedRows)"
        )
        let note = try XCTUnwrap(service.lastDiagnostics?.note)
        XCTAssertTrue(note.contains("Apple Vision纵向重叠切片"), note)
        XCTAssertTrue(note.contains("切片=3"), note)
        XCTAssertTrue(note.contains("1369×2800"), note)
        XCTAssertTrue(note.contains("4MP上限"), note)
        XCTAssertTrue(note.contains("自适应=是"), note)
        XCTAssertFalse(note.contains("primary=1200×5596"), note)
        XCTAssertFalse(note.contains("8MP上限"), note)
        print("GreatWall diagnostics: \(note)")
        print("GreatWall You Saved 6.99 observation: \(savedRows)")
        print("GreatWall rows: \(composedRows)")
    }

    func testCostcoPreparedImageKeepsLegacyScaleAndRows() async throws {
        let image = try imageFromEnvironment("BENCH_COSTCO_IMAGE")
        let service = MLKitReceiptOCRService()
        let layout = try await service.recognizePreparedReceipt(
            in: image,
            didCorrectPerspective: true,
            geometryNote: "bench使用已矫正图，跳过二次透视"
        )
        let rightAmounts = canonicalAmounts(in: layout.lines.filter { $0.x > 0.5 })
        assertContainsMultiset(
            rightAmounts,
            expected: [
                "5.49", "0.60", "5.49", "0.60", "17.99", "14.69", "6.99", "23.98",
                "19.99", "5.97", "15.69", "8.39", "7.99", "133.86"
            ]
        )

        let groupedRows = OCRRowComposer.groupedRows(from: layout.lines)
        assertOCRRowCount(groupedRows, keywords: ["KS", "WATER", "GAL"], amount: "5.49", expected: 2)
        assertOCRRowCount(groupedRows, keywords: ["REDEMP"], amount: "0.60", expected: 2)
        assertOCRRowCount(groupedRows, keywords: ["CHEESE", "BREAD"], amount: "17.99")
        assertOCRRowCount(groupedRows, keywords: ["HORIZON"], amount: "14.69")
        assertOCRRowCount(groupedRows, keywords: ["CAKE", "FLOSS"], amount: "6.99")
        assertOCRRowCount(groupedRows, keywords: ["VTY", "DANISH"], amount: "23.98")
        assertOCRRowCount(groupedRows, keywords: ["PIKE", "PLACE"], amount: "19.99")
        assertOCRRowCount(groupedRows, keywords: ["KOGI", "TERI"], amount: "5.97")
        assertOCRRowCount(groupedRows, keywords: ["KS", "MAC", "NUTS"], amount: "15.69")
        assertOCRRowCount(groupedRows, keywords: ["PASTURE", "EGGS"], amount: "8.39")
        assertOCRRowCount(groupedRows, keywords: ["LYCHEE"], amount: "7.99")

        let composedRows = OCRRowComposer.composedRows(from: layout.lines)
        let note = try XCTUnwrap(service.lastDiagnostics?.note)
        XCTAssertTrue(note.contains("自适应=否"), note)
        XCTAssertTrue(note.contains("primary=1014×3000"), note)
        print("Costco diagnostics: \(note)")
        print("Costco rows: \(composedRows)")
    }

    func testAmountBandOracleRejectsLetterSignAndCurrencyAdjacentCorruptions() {
        XCTAssertEqual(canonicalAmounts(in: "S0.05"), [])
        XCTAssertEqual(canonicalAmounts(in: "B0.77"), [])
        XCTAssertEqual(canonicalAmounts(in: "0.05S"), [])
        XCTAssertEqual(canonicalAmounts(in: "S$0.05"), [])
        XCTAssertEqual(canonicalAmounts(in: "-$0.05"), [])
        XCTAssertEqual(canonicalAmounts(in: "-0.05"), [])
        XCTAssertEqual(canonicalAmounts(in: "0.05-"), [])
        XCTAssertEqual(canonicalAmounts(in: "0.05+"), [])
        XCTAssertEqual(canonicalAmounts(in: "$0.05-"), [])
        XCTAssertEqual(canonicalAmounts(in: "0.05$"), [])
        XCTAssertEqual(canonicalAmounts(in: "$0.05"), ["0.05"])
        XCTAssertEqual(canonicalAmounts(in: "MILK $1.50"), ["1.50"])
    }

    private func imageFromEnvironment(_ key: String) throws -> UIImage {
        guard let path = ProcessInfo.processInfo.environment[key], !path.isEmpty else {
            throw XCTSkip("未设置 \(key)，跳过真实图片 OCR bench")
        }
        let data = try XCTUnwrap(FileManager.default.contents(atPath: path), "无法读取 \(key): \(path)")
        return try XCTUnwrap(UIImage(data: data), "无法读取 \(key): \(path)")
    }

    // Deliberately independent from Core's internal parser: this bench oracle only
    // accepts standalone positive optional-$, 1-3 digit values with a dot/comma
    // and exactly two decimals. Letter/sign-adjacent corruptions are rejected.
    private func canonicalAmounts(in lines: [OCRLine]) -> [String] {
        lines.flatMap { canonicalAmounts(in: $0.text) }
    }

    private func canonicalAmounts(in text: String) -> [String] {
        let pattern = #"(?<![\p{L}\p{N}\$\-\+])\$?[0-9]{1,3}[\.,][0-9]{2}(?![\p{L}\p{N}\$\-\+])"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            return text[range]
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: ",", with: ".")
        }
    }

    private struct AmountBand {
        let name: String
        let y: ClosedRange<Double>
        let expected: String
    }

    private func assertExactlyOneAmount(
        in band: AmountBand,
        lines: [OCRLine],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let bandLines = lines.filter { band.y.contains($0.y) }
        let actual = canonicalAmounts(in: bandLines)
        XCTAssertEqual(
            actual,
            [band.expected],
            "\(band.name) \(band.y) lines: \(bandLines)",
            file: file,
            line: line
        )
        XCTAssertEqual(
            bandLines.filter { canonicalAmounts(in: $0.text) == [band.expected] }.count,
            1,
            "\(band.name) must have exactly one right-column token with a true token box",
            file: file,
            line: line
        )
    }

    private func assertContainsMultiset(
        _ actual: [String],
        expected: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var remaining = actual
        for value in expected {
            guard let index = remaining.firstIndex(of: value) else {
                XCTFail("missing \(value); actual: \(actual)", file: file, line: line)
                continue
            }
            remaining.remove(at: index)
        }
    }

    private func assertOCRRowCount(
        _ rows: [[OCRLine]],
        keywords: [String],
        amount: String,
        expected: Int = 1,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let matchingRows = rows.filter { row in
            let joined = row.map(\.text).joined(separator: " ").uppercased()
            return keywords.allSatisfy(joined.contains)
        }
        XCTAssertEqual(
            matchingRows.count,
            expected,
            "keywords \(keywords) matched: \(matchingRows.map { $0.map(\.text).joined(separator: " ") })",
            file: file,
            line: line
        )
        for row in matchingRows {
            XCTAssertEqual(
                canonicalAmounts(in: row.filter { $0.x > 0.5 }),
                [amount],
                "row: \(row.map(\.text).joined(separator: " "))",
                file: file,
                line: line
            )
        }
    }
}
