import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class CoreModelMapperTests: XCTestCase {
    func testPersonMappingPreservesThemeColor() {
        let model = PersonRecord(name: "Alice", themeColorHex: "#FF3B30", isSelf: false)
        let core = CoreModelMapper.person(from: model)
        XCTAssertEqual(core.name, "Alice")
        XCTAssertEqual(core.themeColorHex, "#FF3B30")
    }
}
