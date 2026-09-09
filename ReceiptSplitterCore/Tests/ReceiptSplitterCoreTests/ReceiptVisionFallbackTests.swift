import XCTest
@testable import ReceiptSplitterCore

final class ReceiptVisionFallbackTests: XCTestCase {
    func testTotalMismatchTriggersVisionFallback() {
        let receipt = makeReceipt(amountMinor: 300, totalMinor: 500, sourceLine: "TEA 3.00")

        let decision = ReceiptVisionFallbackPolicy.decision(for: receipt, layout: layout("TEA 3.00"))

        XCTAssertTrue(decision.shouldEscalate)
        XCTAssertEqual(decision.reasons, [.totalMismatch])
    }

    func testIntrinsicSuspectTriggersEvenWhenPrintedEquationBalances() {
        let receipt = makeReceipt(amountMinor: 0, totalMinor: 0, sourceLine: "FAINT ITEM")

        let decision = ReceiptVisionFallbackPolicy.decision(for: receipt, layout: layout("FAINT ITEM"))

        XCTAssertTrue(decision.shouldEscalate)
        XCTAssertEqual(decision.reasons, [.suspectAmount])
        XCTAssertEqual(decision.suspectItemIndexes, [0])
    }

    func testCleanBalancedReceiptSkipsVisionFallback() {
        let receipt = makeReceipt(amountMinor: 300, totalMinor: 300, sourceLine: "TEA 3.00")

        XCTAssertFalse(ReceiptVisionFallbackPolicy.decision(for: receipt, layout: layout("TEA 3.00")).shouldEscalate)
    }

    func testRequestBuilderUsesDocumentedVisionShapeAndDisablesThinking() throws {
        let image = Data([0xFF, 0xD8, 0xFF])
        let data = try DeepSeekReceiptVisionRequestBuilder.bodyData(
            systemPrompt: "system",
            ocrPrompt: "1| TEA 390",
            previousJSON: "{\"totalMinor\":300}",
            correctionPrompt: "correct",
            jpegData: image
        )
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(body["model"] as? String, "deepseek-v4-flash-vision-exp")
        XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
        XCTAssertEqual((body["response_format"] as? [String: String])?["type"], "json_object")
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user", "assistant", "user"])
        let content = try XCTUnwrap(messages[3]["content"] as? [[String: Any]])
        XCTAssertEqual(content[0]["type"] as? String, "text")
        XCTAssertEqual(content[1]["type"] as? String, "image_url")
        let imageURL = try XCTUnwrap(content[1]["image_url"] as? [String: String])
        XCTAssertEqual(imageURL["detail"], "original")
        XCTAssertEqual(imageURL["url"], "data:image/jpeg;base64,\(image.base64EncodedString())")
    }

    func testFakeVisionResponseDecodesAndMapsOCRLine() throws {
        let fixture = Data("""
        {
          "merchantName": "Great Wall",
          "dateISO8601": "2026-09-08",
          "currency": "USD",
          "items": [
            {"name":"Noodles","quantity":"1","amountMinor":"300","line":"1","taxable":false},
            {"name":"OCR missed item","quantity":1,"amountMinor":698,"line":null,"taxable":false}
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 998,
          "unassignedAmountLines": []
        }
        """.utf8)

        let payload = try JSONDecoder().decode(ReceiptVisionCorrectionPayload.self, from: fixture)
        let receipt = payload.parsedReceipt(rows: ["NOODLES 390"], requestedCurrency: .rmb)

        XCTAssertEqual(receipt.currency, .rmb, "用户选择的货币覆盖模型输出")
        XCTAssertEqual(receipt.items.map(\.amountMinor), [300, 698])
        XCTAssertEqual(receipt.items.map(\.sourceLine), ["NOODLES 390", "OCR missed item"])
        XCTAssertEqual(receipt.rawTextLines, ["NOODLES 390"])
    }

    func testResolverAcceptsStrictlyBetterVisionResult() async {
        let original = makeReceipt(amountMinor: 300, totalMinor: 500, sourceLine: "TEA 390")
        let corrected = makeReceipt(amountMinor: 500, totalMinor: 500, sourceLine: "TEA 390")

        let result = await ReceiptVisionFallbackPolicy.resolving(
            original: original,
            layout: layout("TEA 390")
        ) { corrected }

        XCTAssertEqual(result, corrected)
    }

    func testResolverKeepsTextResultWhenVisionCallFails() async {
        let original = makeReceipt(amountMinor: 300, totalMinor: 500, sourceLine: "TEA 390")

        let result = await ReceiptVisionFallbackPolicy.resolving(
            original: original,
            layout: layout("TEA 390")
        ) { throw URLError(.timedOut) }

        XCTAssertEqual(result, original)
    }

    func testResolverRejectsParseableButWorseVisionResult() async {
        let original = makeReceipt(amountMinor: 500, totalMinor: 500, sourceLine: "TEA 5.00")
        let worse = makeReceipt(amountMinor: 100, totalMinor: 500, sourceLine: "TEA 5.00")

        let result = await ReceiptVisionFallbackPolicy.resolving(
            original: original,
            layout: layout("TEA 5.00")
        ) { worse }

        XCTAssertEqual(result, original)
    }

    private func makeReceipt(amountMinor: Int, totalMinor: Int, sourceLine: String) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "Shop",
            dateISO8601: "",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Tea", quantity: 1, amountMinor: amountMinor, sourceLine: sourceLine)],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: totalMinor,
            unassignedAmountLines: []
        )
    }

    private func layout(_ text: String) -> OCRLayout {
        OCRLayout(lines: [OCRLine(text: text, x: 0, y: 0.8, width: 1, height: 0.05)])
    }
}
