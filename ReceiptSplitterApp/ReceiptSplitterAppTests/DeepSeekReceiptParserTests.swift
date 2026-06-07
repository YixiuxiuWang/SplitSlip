import Foundation
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class DeepSeekReceiptParserTests: XCTestCase {
    func testRequestUsesJSONModeAndOCRLayout() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")

        let request = try parser.makeRequest(
            layout: OCRLayout(lines: [
                OCRLine(text: "MILK 5.00", x: 0.1, y: 0.8, width: 0.4, height: 0.04)
            ]),
            currency: Currency.usd,
            peopleNames: ["Alice"]
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")

        let body = try requestBodyJSON(from: request)
        XCTAssertEqual(body["model"] as? String, "deepseek-chat")

        let responseFormat = try XCTUnwrap(body["response_format"] as? [String: String])
        XCTAssertEqual(responseFormat["type"], "json_object")

        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"], "system")
        let systemContent: String = try XCTUnwrap(messages[0]["content"])
        XCTAssertTrue(systemContent.contains("Do not calculate split balances"))
        XCTAssertEqual(messages[1]["role"], "user")

        let prompt: String = try XCTUnwrap(messages[1]["content"])
        XCTAssertTrue(prompt.contains("MILK 5.00"))
        XCTAssertTrue(prompt.contains("Currency: USD"))
        XCTAssertTrue(prompt.contains("Known people: Alice"))
        XCTAssertTrue(prompt.contains("x:0.1 y:0.8 w:0.4 h:0.04"))
        XCTAssertTrue(prompt.contains("\"name\""))
        XCTAssertTrue(prompt.contains("\"quantity\""))
        XCTAssertTrue(prompt.contains("amountMinor"))
        XCTAssertTrue(prompt.contains("sourceLine"))
        XCTAssertTrue(prompt.contains("integer minor units"))
        XCTAssertTrue(prompt.contains("no decimals"))
    }

    private func requestBodyJSON(from request: URLRequest) throws -> [String: Any] {
        let bodyData = try XCTUnwrap(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: bodyData)
        return try XCTUnwrap(json as? [String: Any])
    }
}
