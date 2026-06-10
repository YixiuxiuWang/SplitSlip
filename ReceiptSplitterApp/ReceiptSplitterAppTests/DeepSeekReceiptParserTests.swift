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
        XCTAssertTrue(prompt.contains("coupon"))
        XCTAssertTrue(prompt.contains("promotion"))
        XCTAssertTrue(prompt.contains("discountMinor"))
        XCTAssertTrue(prompt.contains("items + tax + tip - discount = total"))
    }

    func testParseDecodesJSONMessageContentIntoParsedReceipt() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let parser = DeepSeekReceiptParser(apiKey: "sk-test", session: session)
        let content = """
        {
          "merchantName": "早市",
          "dateISO8601": "2026-06-07",
          "currency": "RMB",
          "items": [
            { "name": "包子", "quantity": 1, "amountMinor": 750, "sourceLine": "包子 7.50" },
            { "name": "豆浆", "quantity": 1, "amountMinor": 500, "sourceLine": "豆浆 5.00" }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 1250,
          "unassignedAmountLines": []
        }
        """
        let responseData = try JSONSerialization.data(withJSONObject: [
            "choices": [
                ["message": ["content": content]]
            ]
        ])
        StubURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ))
            return (response, responseData)
        }

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "包子 7.50", x: 0, y: 0, width: 1, height: 0.1)]),
            currency: .rmb,
            peopleNames: ["Alice"]
        )

        XCTAssertEqual(receipt.merchantName, "早市")
        XCTAssertEqual(receipt.currency, .rmb)
        XCTAssertEqual(receipt.totalMinor, 1250)
        XCTAssertEqual(receipt.items.map(\.name), ["包子", "豆浆"])
        XCTAssertEqual(receipt.items.map(\.amountMinor), [750, 500])
    }

    private func requestBodyJSON(from request: URLRequest) throws -> [String: Any] {
        let bodyData = try XCTUnwrap(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: bodyData)
        return try XCTUnwrap(json as? [String: Any])
    }
}

private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let requestHandler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try requestHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
