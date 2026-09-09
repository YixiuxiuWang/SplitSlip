import Foundation
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class ReceiptItemTranslatorTests: XCTestCase {
    override func tearDown() {
        TranslatorStubURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testMakeRequestBuildsTranslationPrompt() throws {
        let translator = DeepSeekReceiptItemTranslator(apiKey: "sk-test")

        let request = try translator.makeRequest(
            itemNames: ["SYNEAR DUMPLING PORK CELERY", "BEEF BANANA SHANK"],
            merchantName: "99 Ranch Market"
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")

        let body = try requestBodyJSON(from: request)
        XCTAssertEqual(body["model"] as? String, "deepseek-v4-flash")
        XCTAssertEqual(body["temperature"] as? Int, 0)
        let responseFormat = try XCTUnwrap(body["response_format"] as? [String: String])
        XCTAssertEqual(responseFormat["type"], "json_object")
        let thinking = try XCTUnwrap(body["thinking"] as? [String: String])
        XCTAssertEqual(thinking["type"], "disabled")

        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"], "system")
        let systemContent = try XCTUnwrap(messages[0]["content"])
        XCTAssertTrue(systemContent.contains("简体中文"))
        XCTAssertTrue(systemContent.contains("translations"))
        // 提示词必须告诉模型输入来自 OCR、可能有残片，并且残片要**丢掉**。
        // 早先写的是「无法确定含义的商品名保留原文」，那条规则让模型把
        // `N ASS4` 这种乱码原样留下，再把认得出的部分译成中文，
        // 产出 `N ASS4 茉莉牛奶绿` 这类中英混杂的名字。
        XCTAssertTrue(systemContent.contains("OCR"), "要让模型知道输入是 OCR 产物")
        XCTAssertTrue(systemContent.contains("丢掉"), "要明确要求丢弃识别残片")
        // 整名不可辨时仍应原样返回，别让模型编一个。
        XCTAssertTrue(systemContent.contains("原样返回输入"))

        let userContent = try XCTUnwrap(messages[1]["content"])
        XCTAssertTrue(userContent.contains("99 Ranch Market"))
        XCTAssertTrue(userContent.contains("SYNEAR DUMPLING PORK CELERY"))
        XCTAssertTrue(userContent.contains("BEEF BANANA SHANK"))
    }

    func testTranslateDecodesMappingWithIconsFromResponse() async throws {
        let translator = makeStubbedTranslator()
        TranslatorStubURLProtocol.stubContent("""
        {"translations": {"SYNEAR DUMPLING PORK CELERY": {"name": "思念猪肉芹菜水饺", "icon": "🥟"}, "BEEF BANANA SHANK": {"name": "牛腱子", "icon": "🥩"}}}
        """)

        let mapping = try await translator.translate(
            itemNames: ["SYNEAR DUMPLING PORK CELERY", "BEEF BANANA SHANK"],
            merchantName: "99 Ranch Market"
        )

        XCTAssertEqual(mapping, [
            "SYNEAR DUMPLING PORK CELERY": TranslatedReceiptItem(name: "思念猪肉芹菜水饺", icon: "🥟"),
            "BEEF BANANA SHANK": TranslatedReceiptItem(name: "牛腱子", icon: "🥩")
        ])
    }

    func testTranslateToleratesLegacyPlainStringValues() async throws {
        let translator = makeStubbedTranslator()
        TranslatorStubURLProtocol.stubContent("""
        {"translations": {"BEEF BANANA SHANK": "牛腱子"}}
        """)

        let mapping = try await translator.translate(itemNames: ["BEEF BANANA SHANK"], merchantName: "99 Ranch")

        XCTAssertEqual(mapping, ["BEEF BANANA SHANK": TranslatedReceiptItem(name: "牛腱子", icon: nil)])
    }

    func testServiceTranslatesItemsAndStoresNewEntriesInCache() async {
        let cache = InMemoryTranslationCache()
        let service = ReceiptItemTranslationService(translator: makeStubbedTranslator(), cache: cache)
        TranslatorStubURLProtocol.stubContent("""
        {"translations": {"SYNEAR DUMPLING PORK CELERY": {"name": "思念猪肉芹菜水饺", "icon": "🥟"}}}
        """)

        let receipt = makeReceipt(itemNames: ["SYNEAR DUMPLING PORK CELERY", "包子"])
        let translated = await service.translatingItemNames(in: receipt)

        XCTAssertEqual(translated.items.map(\.name), ["思念猪肉芹菜水饺", "包子"])
        XCTAssertEqual(translated.items.map(\.sourceLine), receipt.items.map(\.sourceLine), "sourceLine 保留原文不动")
        XCTAssertEqual(cache.stored["synear dumpling pork celery"], TranslatedReceiptItem(name: "思念猪肉芹菜水饺", icon: "🥟"))
        XCTAssertEqual(cache.stored["思念猪肉芹菜水饺"], TranslatedReceiptItem(name: "思念猪肉芹菜水饺", icon: "🥟"), "按译名也建索引，展示层按中文名查 emoji")
    }

    func testServiceUsesCacheWithoutCallingAPI() async {
        let cache = InMemoryTranslationCache()
        cache.stored["synear dumpling pork celery"] = TranslatedReceiptItem(name: "思念猪肉芹菜水饺", icon: "🥟")
        let service = ReceiptItemTranslationService(translator: makeStubbedTranslator(), cache: cache)
        var requestCount = 0
        TranslatorStubURLProtocol.requestHandler = { request in
            requestCount += 1
            return try TranslatorStubURLProtocol.successResponse(for: request, content: "{\"translations\": {}}")
        }

        let receipt = makeReceipt(itemNames: ["SYNEAR  DUMPLING  PORK CELERY"])
        let translated = await service.translatingItemNames(in: receipt)

        XCTAssertEqual(requestCount, 0, "缓存命中时不应调用 API（含多余空格也应命中）")
        XCTAssertEqual(translated.items.map(\.name), ["思念猪肉芹菜水饺"])
    }

    func testServiceKeepsOriginalNamesWhenAPIFails() async {
        let cache = InMemoryTranslationCache()
        let service = ReceiptItemTranslationService(translator: makeStubbedTranslator(), cache: cache)
        TranslatorStubURLProtocol.requestHandler = { request in
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badURL)
            }
            return (response, Data())
        }

        let receipt = makeReceipt(itemNames: ["SYNEAR DUMPLING PORK CELERY"])
        let translated = await service.translatingItemNames(in: receipt)

        XCTAssertEqual(translated.items.map(\.name), ["SYNEAR DUMPLING PORK CELERY"])
        XCTAssertTrue(cache.stored.isEmpty)
    }

    func testServiceSkipsChineseNamesWithoutCallingAPI() async {
        let cache = InMemoryTranslationCache()
        let service = ReceiptItemTranslationService(translator: makeStubbedTranslator(), cache: cache)
        var requestCount = 0
        TranslatorStubURLProtocol.requestHandler = { request in
            requestCount += 1
            return try TranslatorStubURLProtocol.successResponse(for: request, content: "{\"translations\": {}}")
        }

        let receipt = makeReceipt(itemNames: ["包子", "豆浆"])
        let translated = await service.translatingItemNames(in: receipt)

        XCTAssertEqual(requestCount, 0)
        XCTAssertEqual(translated.items.map(\.name), ["包子", "豆浆"])
    }

    private func makeStubbedTranslator() -> DeepSeekReceiptItemTranslator {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslatorStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return DeepSeekReceiptItemTranslator(apiKey: "sk-test", session: session)
    }

    private func makeReceipt(itemNames: [String]) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "99 Ranch Market",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: itemNames.map { name in
                ParsedReceiptItem(name: name, quantity: 1, amountMinor: 100, sourceLine: "\(name) $1.00")
            },
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: itemNames.count * 100,
            unassignedAmountLines: []
        )
    }

    private func requestBodyJSON(from request: URLRequest) throws -> [String: Any] {
        let bodyData = try XCTUnwrap(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: bodyData)
        return try XCTUnwrap(json as? [String: Any])
    }
}

private final class InMemoryTranslationCache: ReceiptItemTranslationCaching {
    var stored: [String: TranslatedReceiptItem] = [:]

    func translation(forNormalizedName name: String) -> TranslatedReceiptItem? {
        stored[name]
    }

    func store(_ translations: [String: TranslatedReceiptItem]) {
        for (key, value) in translations {
            stored[key] = value
        }
    }
}

private final class TranslatorStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func stubContent(_ content: String) {
        requestHandler = { request in
            try successResponse(for: request, content: content)
        }
    }

    static func successResponse(for request: URLRequest, content: String) throws -> (HTTPURLResponse, Data) {
        let responseData = try JSONSerialization.data(withJSONObject: [
            "choices": [
                ["message": ["content": content]]
            ]
        ])
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (response, responseData)
    }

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
