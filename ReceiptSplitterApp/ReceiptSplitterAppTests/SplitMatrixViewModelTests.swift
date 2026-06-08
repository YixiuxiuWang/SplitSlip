import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class SplitMatrixViewModelTests: XCTestCase {
    func testTogglingPersonAddsEqualShare() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let vm = SplitMatrixViewModel(items: [item], people: [alice])
        vm.toggle(person: alice, for: item)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 500)
    }

    func testRMBReceiptFormatsItemAndShareAmountsAsRMB() throws {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "豆浆", quantity: 1, amountMinor: 800, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let vm = SplitMatrixViewModel(items: [item], people: [alice], currency: .rmb)

        vm.toggle(person: alice, for: item)

        XCTAssertEqual(vm.itemAmountDisplayString(for: item), "¥8.00")
        XCTAssertEqual(try XCTUnwrap(vm.shareAmountDisplayString(itemId: item.id, personId: alice.id)), "¥8.00")
    }
}
