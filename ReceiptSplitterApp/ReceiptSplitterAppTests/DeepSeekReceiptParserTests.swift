import Foundation
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class DeepSeekReceiptParserTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testClassifierDetectsOnlineOrderScreenshots() {
        let layout = OCRLayout(lines: [
            OCRLine(text: "Order summary", x: 0, y: 0, width: 1, height: 0.1),
            OCRLine(text: "Order # 111-7369152-8041812", x: 0, y: 0.1, width: 1, height: 0.1),
            OCRLine(text: "Item(s) Subtotal: $106.34", x: 0, y: 0.2, width: 1, height: 0.1),
            OCRLine(text: "Shipping & Handling: $2.99", x: 0, y: 0.3, width: 1, height: 0.1),
            OCRLine(text: "Estimated tax to be collected: $10.36", x: 0, y: 0.4, width: 1, height: 0.1),
            OCRLine(text: "Grand Total: $116.70", x: 0, y: 0.5, width: 1, height: 0.1)
        ])

        XCTAssertEqual(ReceiptInputClassifier.classify(layout: layout), .onlineOrder)
    }

    func testClassifierDetectsPhysicalReceipts() {
        let layout = OCRLayout(lines: [
            OCRLine(text: "99 Ranch Market #208", x: 0, y: 0, width: 1, height: 0.1),
            OCRLine(text: "SYNEAR DUMPLING PORK CELERY $3.69 F", x: 0, y: 0.1, width: 1, height: 0.1),
            OCRLine(text: "PROMOTION", x: 0, y: 0.2, width: 1, height: 0.1),
            OCRLine(text: "You Saved: $3.50", x: 0, y: 0.3, width: 1, height: 0.1),
            OCRLine(text: "COLLEGE STUDENT 5% OFF: -$3.24", x: 0, y: 0.4, width: 1, height: 0.1),
            OCRLine(text: "TOTAL $61.47", x: 0, y: 0.5, width: 1, height: 0.1)
        ])

        XCTAssertEqual(ReceiptInputClassifier.classify(layout: layout), .physicalReceipt)
    }

    func testRequestUsesJSONModeAndOCRLayout() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")

        let request = try parser.makeRequest(
            layout: OCRLayout(lines: [
                OCRLine(text: "MILK 5.00", x: 0.1, y: 0.8, width: 0.4, height: 0.04)
            ]),
            currency: Currency.usd
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.timeoutInterval, 60, "流式请求的空闲超时，给排队首 token 留余量")

        let body = try requestBodyJSON(from: request)
        XCTAssertEqual(body["model"] as? String, "deepseek-v4-flash", "首轮用快模型保证延迟")
        XCTAssertEqual(body["temperature"] as? Int, 0)
        XCTAssertEqual(body["max_tokens"] as? Int, 8192)
        XCTAssertEqual(body["stream"] as? Bool, true, "流式接收避免整段生成期间空闲超时")
        let thinking = try XCTUnwrap(body["thinking"] as? [String: String], "必须显式关闭思考模式")
        XCTAssertEqual(thinking["type"], "disabled", "v4 默认开思考，推理会吃光 max_tokens 导致正文为空")

        let responseFormat = try XCTUnwrap(body["response_format"] as? [String: String])
        XCTAssertEqual(responseFormat["type"], "json_object")

        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"], "system")
        XCTAssertEqual(messages[1]["role"], "user")

        let systemContent: String = try XCTUnwrap(messages[0]["content"])
        XCTAssertTrue(systemContent.contains("Do not calculate split balances"))
        XCTAssertTrue(systemContent.contains("\"name\""))
        XCTAssertTrue(systemContent.contains("\"quantity\""))
        XCTAssertTrue(systemContent.contains("amountMinor"))
        XCTAssertTrue(systemContent.contains("\"line\": Int"))
        XCTAssertTrue(systemContent.contains("cleaned of prices, quantities, and tax flag markers"))
        XCTAssertTrue(systemContent.contains("never echo the line text back"))
        XCTAssertTrue(systemContent.contains("integer minor units"))
        XCTAssertTrue(systemContent.contains("no decimals"))
        XCTAssertTrue(systemContent.contains("dateISO8601 must be exactly YYYY-MM-DD"))
        XCTAssertTrue(systemContent.contains("never invent a date"))
        XCTAssertTrue(systemContent.contains("currency must be exactly the currency stated in the user message"))
        XCTAssertTrue(systemContent.contains("not the unit price"))
        XCTAssertTrue(systemContent.contains("discountMinor"))
        XCTAssertTrue(systemContent.contains("items + tax + tip - discount = total"))
        XCTAssertTrue(systemContent.contains("exactly one item per printed merchandise line"))

        let prompt: String = try XCTUnwrap(messages[1]["content"])
        XCTAssertTrue(prompt.contains("1| MILK 5.00"), "小票行带编号供模型按行号引用")
        XCTAssertTrue(prompt.contains("Currency: USD"))
        XCTAssertTrue(prompt.contains("Receipt lines in reading order:"))
        XCTAssertTrue(prompt.contains("coupon"))
        XCTAssertTrue(prompt.contains("promotion"))
        XCTAssertTrue(prompt.contains("college student off"))
        XCTAssertTrue(prompt.contains("SAVINGS TOTAL"))
        XCTAssertTrue(prompt.contains("Saving grand total"))
        XCTAssertTrue(prompt.contains("Do not put informational savings summaries"))
        XCTAssertTrue(prompt.contains("retail/list-price savings"))
        XCTAssertTrue(prompt.contains("double-count the discount"), "提示 INSTANT SAVINGS 汇总不要重复计入优惠")
        XCTAssertTrue(prompt.contains("PROMOTION is a section label"))
        XCTAssertTrue(prompt.contains("never copy it into taxMinor"), "明确告诉模型 SUBTOTAL/小计 不是税费")
        XCTAssertTrue(prompt.contains("Shipping & Handling"))
        XCTAssertTrue(prompt.contains("Free Shipping"))
        XCTAssertTrue(prompt.contains("Total before tax"))
        XCTAssertFalse(prompt.contains("Known people"))
    }

    func testRequestMergesSameRowOCRSegmentsIntoSingleLines() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")

        let request = try parser.makeRequest(
            layout: OCRLayout(lines: [
                OCRLine(text: "E 9900000000 CA REDEMP VA", x: 0.05, y: 0.805, width: 0.5, height: 0.03),
                OCRLine(text: "0.60", x: 0.8, y: 0.8, width: 0.1, height: 0.03),
                OCRLine(text: "931484 KS WATER GAL", x: 0.05, y: 0.755, width: 0.5, height: 0.03),
                OCRLine(text: "5.49", x: 0.8, y: 0.75, width: 0.1, height: 0.03)
            ]),
            currency: .usd
        )

        let prompt = try userPrompt(from: request)
        XCTAssertTrue(prompt.contains("1| E 9900000000 CA REDEMP VA 0.60"))
        XCTAssertTrue(prompt.contains("2| 931484 KS WATER GAL 5.49"))
    }

    func testRequestUsesOnlineOrderPromptForOrderScreenshot() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")

        let request = try parser.makeRequest(
            layout: OCRLayout(lines: [
                OCRLine(text: "Order summary", x: 0, y: 0, width: 1, height: 0.1),
                OCRLine(text: "Item(s) Subtotal: $106.34", x: 0, y: 0.1, width: 1, height: 0.1),
                OCRLine(text: "Shipping & Handling: $2.99", x: 0, y: 0.2, width: 1, height: 0.1),
                OCRLine(text: "Free Shipping: -$2.99", x: 0, y: 0.3, width: 1, height: 0.1),
                OCRLine(text: "Grand Total: $116.70", x: 0, y: 0.4, width: 1, height: 0.1)
            ]),
            currency: .usd
        )

        let prompt = try userPrompt(from: request)
        XCTAssertTrue(prompt.contains("Parsing mode: online order screenshot"))
        XCTAssertTrue(prompt.contains("Order summary"))
        XCTAssertTrue(prompt.contains("Item(s) Subtotal"))
        XCTAssertTrue(prompt.contains("Grand Total"))
        XCTAssertTrue(prompt.contains("Do not treat Free Shipping as a merchandise coupon when it offsets Shipping & Handling"))
        XCTAssertFalse(prompt.contains("PROMOTION is a section label"))
    }

    func testRequestUsesPhysicalReceiptPromptForStoreReceipt() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")

        let request = try parser.makeRequest(
            layout: OCRLayout(lines: [
                OCRLine(text: "99 Ranch Market #208", x: 0, y: 0, width: 1, height: 0.1),
                OCRLine(text: "PROMOTION", x: 0, y: 0.1, width: 1, height: 0.1),
                OCRLine(text: "You Saved: $3.50", x: 0, y: 0.2, width: 1, height: 0.1),
                OCRLine(text: "COLLEGE STUDENT 5% OFF: -$3.24", x: 0, y: 0.3, width: 1, height: 0.1),
                OCRLine(text: "TOTAL $61.47", x: 0, y: 0.4, width: 1, height: 0.1)
            ]),
            currency: .usd
        )

        let prompt = try userPrompt(from: request)
        XCTAssertTrue(prompt.contains("Parsing mode: physical store receipt"))
        XCTAssertTrue(prompt.contains("PROMOTION is a section label"))
        XCTAssertTrue(prompt.contains("retail/list-price savings"))
        XCTAssertTrue(prompt.contains("tax flag"))
        XCTAssertTrue(prompt.contains("CA REDEMP VA"))
        XCTAssertTrue(prompt.contains("must never be dropped"))
        XCTAssertTrue(prompt.contains("trailing minus sign"))
        XCTAssertTrue(prompt.contains("BEEF CHUCK 8.00-"))
        XCTAssertFalse(prompt.contains("Item(s) Subtotal"))
    }

    func testRepairRequestIncludesPreviousJSONAndIssueFeedback() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")
        let previousReceipt = ParsedReceipt(
            merchantName: "Campus Cafe",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Sandwich", quantity: 1, amountMinor: 1000, sourceLine: "Sandwich 10.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 900,
            unassignedAmountLines: []
        )

        let request = try parser.makeRepairRequest(
            layout: OCRLayout(lines: [OCRLine(text: "Sandwich 10.00", x: 0, y: 0, width: 1, height: 0.1)]),
            currency: .usd,
            previousReceipt: previousReceipt,
            issues: [.totalMismatch(expectedMinor: 1000, actualMinor: 900)]
        )

        let body = try requestBodyJSON(from: request)
        XCTAssertEqual(body["model"] as? String, "deepseek-v4-pro", "修复重试升级到强模型")
        let repairThinking = try XCTUnwrap(body["thinking"] as? [String: String], "必须显式关闭思考模式")
        XCTAssertEqual(repairThinking["type"], "disabled", "v4 默认开思考，推理会吃光 max_tokens 导致正文为空")
        XCTAssertEqual(body["temperature"] as? Int, 0)
        XCTAssertEqual(body["max_tokens"] as? Int, 8192)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(request.timeoutInterval, 60)

        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0]["role"], "system")
        XCTAssertEqual(messages[1]["role"], "user")
        XCTAssertEqual(messages[2]["role"], "assistant")
        XCTAssertEqual(messages[3]["role"], "user")

        let assistantContent = try XCTUnwrap(messages[2]["content"])
        XCTAssertTrue(assistantContent.contains("\"merchantName\":\"Campus Cafe\""))
        XCTAssertTrue(assistantContent.contains("\"totalMinor\":900"))
        XCTAssertTrue(assistantContent.contains("\"line\":1"), "assistant 回放也用行号引用")
        XCTAssertFalse(assistantContent.contains("sourceLine"))

        let feedback = try XCTUnwrap(messages[3]["content"])
        XCTAssertTrue(feedback.contains("items + tax + tip - discount = 1000 but totalMinor is 900"))
        XCTAssertTrue(feedback.contains("do not invent amounts"))
    }

    func testVisionRequestCarriesOCRDraftImageAndV4SafetyFields() throws {
        let parser = DeepSeekReceiptParser(apiKey: "sk-test")
        let layout = OCRLayout(lines: [
            OCRLine(text: "NOODLES 390", x: 0, y: 0.8, width: 1, height: 0.05)
        ])
        let previous = ParsedReceipt(
            merchantName: "Great Wall",
            dateISO8601: "",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Noodles", quantity: 1, amountMinor: 390, sourceLine: "NOODLES 390")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 300,
            unassignedAmountLines: []
        )
        let jpegData = Data([0xFF, 0xD8, 0xFF])

        let request = try parser.makeVisionRequest(
            layout: layout,
            currency: .usd,
            previousReceipt: previous,
            jpegData: jpegData
        )
        let body = try requestBodyJSON(from: request)

        XCTAssertEqual(body["model"] as? String, "deepseek-v4-flash-vision-exp")
        XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
        XCTAssertEqual(request.timeoutInterval, 60)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertTrue((messages[1]["content"] as? String)?.contains("1| NOODLES 390") == true)
        XCTAssertTrue((messages[2]["content"] as? String)?.contains("\"amountMinor\":390") == true)
        let correctionBlocks = try XCTUnwrap(messages[3]["content"] as? [[String: Any]])
        XCTAssertTrue((correctionBlocks[0]["text"] as? String)?.contains("photograph is the source of truth") == true)
        let imageBlock = try XCTUnwrap(correctionBlocks[1]["image_url"] as? [String: String])
        XCTAssertEqual(imageBlock["detail"], "original")
        XCTAssertEqual(imageBlock["url"], "data:image/jpeg;base64,\(jpegData.base64EncodedString())")
    }

    func testVisionCorrectionParsesFakeResponseAndRestoresOCRSourceLines() async throws {
        let parser = makeStubbedParser()
        let layout = OCRLayout(lines: [
            OCRLine(text: "NOODLES 390", x: 0, y: 0.8, width: 1, height: 0.05)
        ])
        let previous = ParsedReceipt(
            merchantName: "Great Wall",
            dateISO8601: "",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Noodles", quantity: 1, amountMinor: 390, sourceLine: "NOODLES 390")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 998,
            unassignedAmountLines: []
        )
        let fixture = """
        {"merchantName":"Great Wall","dateISO8601":"","currency":"USD","items":[
          {"name":"Noodles","quantity":1,"amountMinor":300,"line":1,"taxable":false},
          {"name":"OCR missed item","quantity":1,"amountMinor":698,"line":null,"taxable":false}
        ],"taxMinor":0,"tipMinor":0,"discountMinor":0,"totalMinor":998,"unassignedAmountLines":[]}
        """
        try StubURLProtocol.stubSingleResponse(content: fixture)

        let corrected = try await parser.correctUsingVision(
            layout: layout,
            currency: .usd,
            previousReceipt: previous,
            jpegData: Data([0xFF, 0xD8, 0xFF])
        )

        XCTAssertEqual(corrected.items.map(\.amountMinor), [300, 698])
        XCTAssertEqual(corrected.items.map(\.sourceLine), ["NOODLES 390", "OCR missed item"])
        XCTAssertEqual(ParsedReceiptValidator.validate(corrected), [])
    }

    func testVisionImageCompressorCapsLongEdgeAt2400Pixels() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 1500))
        }

        let data = try XCTUnwrap(ReceiptVisionImageCompressor.jpegData(from: image))
        let compressed = try XCTUnwrap(UIImage(data: data)?.cgImage)

        XCTAssertEqual(compressed.width, 2400)
        XCTAssertEqual(compressed.height, 1200)
    }

    func testParseDecodesJSONMessageContentIntoParsedReceipt() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "早市",
          "dateISO8601": "2026-06-07",
          "currency": "RMB",
          "items": [
            { "name": "包子", "quantity": 1, "amountMinor": 750, "line": 1 },
            { "name": "豆浆", "quantity": 1, "amountMinor": 500, "line": 2 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 1250,
          "unassignedAmountLines": []
        }
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [
                OCRLine(text: "包子 7.50", x: 0, y: 0.8, width: 1, height: 0.05),
                OCRLine(text: "豆浆 5.00", x: 0, y: 0.7, width: 1, height: 0.05)
            ]),
            currency: .rmb
        )

        XCTAssertEqual(receipt.merchantName, "早市")
        XCTAssertEqual(receipt.currency, .rmb)
        XCTAssertEqual(receipt.totalMinor, 1250)
        XCTAssertEqual(receipt.items.map(\.name), ["包子", "豆浆"])
        XCTAssertEqual(receipt.items.map(\.amountMinor), [750, 500])
        XCTAssertEqual(receipt.items.map(\.sourceLine), ["包子 7.50", "豆浆 5.00"], "行号应回填为对应的 OCR 原文")
    }

    func testChunkOwnedRangesPartitionRows() {
        XCTAssertEqual(DeepSeekReceiptParser.chunkOwnedRanges(totalRows: 30, chunkSize: 12), [1...12, 13...24, 25...30])
        XCTAssertEqual(DeepSeekReceiptParser.chunkOwnedRanges(totalRows: 10, chunkSize: 12), [1...10])
        XCTAssertEqual(DeepSeekReceiptParser.chunkOwnedRanges(totalRows: 24, chunkSize: 12), [1...12, 13...24])
        XCTAssertEqual(DeepSeekReceiptParser.chunkOwnedRanges(totalRows: 0, chunkSize: 12), [])
    }

    func testParseSplitsLongReceiptAndPrefersPrintedTotalOverCardAmount() async throws {
        let parser = makeStubbedParser()
        var lines: [OCRLine] = []
        for index in 0..<24 {
            lines.append(OCRLine(text: "ITEM\(index + 1) 1.00", x: 0, y: 1.0 - Double(index) * 0.03, width: 1, height: 0.02))
        }
        lines.append(OCRLine(text: "SUBTOTAL 24.00", x: 0, y: 1.0 - 24.0 * 0.03, width: 1, height: 0.02))
        lines.append(OCRLine(text: "**** TOTAL 24.00", x: 0, y: 1.0 - 25.0 * 0.03, width: 1, height: 0.02))
        for index in 26..<36 {
            lines.append(OCRLine(text: "FOOTER \(index + 1)", x: 0, y: 1.0 - Double(index) * 0.03, width: 1, height: 0.02))
        }
        lines.append(OCRLine(text: "CARD AMOUNT: 25.00", x: 0, y: 1.0 - 36.0 * 0.03, width: 1, height: 0.02))

        func chunkContent(range: ClosedRange<Int>?, contextLine: Int?, merchant: String, totalMinor: Int) -> String {
            var itemParts: [String] = []
            if let range {
                itemParts = range.map { "{\"name\": \"商品\($0)\", \"quantity\": 1, \"amountMinor\": 100, \"line\": \($0)}" }
            }
            if let contextLine {
                itemParts.append("{\"name\": \"越界商品\", \"quantity\": 1, \"amountMinor\": 100, \"line\": \(contextLine)}")
            }
            if range != nil {
                itemParts.append("{\"name\": \"重复商品\", \"quantity\": 1, \"amountMinor\": 100, \"line\": \(range!.lowerBound)}")
            }
            return """
            {"merchantName": "\(merchant)", "dateISO8601": "", "currency": "USD", "items": [\(itemParts.joined(separator: ","))], "taxMinor": 0, "tipMinor": 0, "discountMinor": 0, "totalMinor": \(totalMinor), "unassignedAmountLines": []}
            """
        }
        let chunk1 = chunkContent(range: 1...12, contextLine: 13, merchant: "Costco Wholesale", totalMinor: 0)
        let chunk2 = chunkContent(range: 13...24, contextLine: 12, merchant: "", totalMinor: 0)
        let chunk3 = chunkContent(range: nil, contextLine: nil, merchant: "", totalMinor: 2400)
        let chunk4 = chunkContent(range: nil, contextLine: nil, merchant: "", totalMinor: 2500)

        let lock = NSLock()
        nonisolated(unsafe) var requestCount = 0
        StubURLProtocol.requestHandler = { request in
            let body = StubURLProtocol.bodyString(of: request)
            lock.lock()
            requestCount += 1
            lock.unlock()
            let content: String
            if body.contains("lines 1 through 12") {
                content = chunk1
            } else if body.contains("lines 13 through 24") {
                content = chunk2
            } else if body.contains("lines 25 through 36") {
                content = chunk3
            } else if body.contains("lines 37 through 37") {
                content = chunk4
            } else {
                throw URLError(.unsupportedURL)
            }
            return try StubURLProtocol.successResponse(for: request, content: content)
        }

        let receipt = try await parser.parse(layout: OCRLayout(lines: lines), currency: .usd)

        // parse 已返回，所有分片请求结束，无并发写入，可直接读
        XCTAssertEqual(requestCount, 4, "37 行应切成 4 个并行分片，且合并结果有效时不触发修复轮")
        XCTAssertEqual(receipt.items.count, 24)
        XCTAssertEqual(receipt.items.first?.name, "商品1")
        XCTAssertEqual(receipt.items.first?.sourceLine, "ITEM1 1.00")
        XCTAssertEqual(receipt.items.last?.name, "商品24")
        XCTAssertEqual(receipt.items.last?.sourceLine, "ITEM24 1.00")
        XCTAssertFalse(receipt.items.contains { $0.name == "越界商品" }, "上下文行的 item 必须被归属分片过滤掉")
        XCTAssertFalse(receipt.items.contains { $0.name == "重复商品" }, "重复引用同一打印行的 item 必须去重")
        XCTAssertEqual(receipt.merchantName, "Costco Wholesale")
        XCTAssertEqual(receipt.totalMinor, 2400, "明确 TOTAL 不能被票尾 CARD AMOUNT 的更大值覆盖")
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseSalvagesFailedChunkWithLocalDraftAndStillMerges() async throws {
        let parser = makeStubbedParser()
        var lines: [OCRLine] = []
        for index in 0..<24 {
            lines.append(OCRLine(text: "ITEM\(index + 1) 1.00", x: 0, y: 1.0 - Double(index) * 0.03, width: 1, height: 0.02))
        }
        lines.append(OCRLine(text: "SUBTOTAL 24.00", x: 0, y: 1.0 - 24.0 * 0.03, width: 1, height: 0.02))
        lines.append(OCRLine(text: "**** TOTAL 24.00", x: 0, y: 1.0 - 25.0 * 0.03, width: 1, height: 0.02))

        func chunkContent(range: ClosedRange<Int>?, totalMinor: Int) -> String {
            let itemParts = (range.map { range in
                range.map { "{\"name\": \"商品\($0)\", \"quantity\": 1, \"amountMinor\": 100, \"line\": \($0)}" }
            } ?? []).joined(separator: ",")
            return """
            {"merchantName": "Costco", "dateISO8601": "", "currency": "USD", "items": [\(itemParts)], "taxMinor": 0, "tipMinor": 0, "discountMinor": 0, "totalMinor": \(totalMinor), "unassignedAmountLines": []}
            """
        }
        let chunk1 = chunkContent(range: 1...12, totalMinor: 0)
        let chunk3 = chunkContent(range: nil, totalMinor: 2400)

        let lock = NSLock()
        nonisolated(unsafe) var requestCount = 0
        StubURLProtocol.requestHandler = { request in
            let body = StubURLProtocol.bodyString(of: request)
            lock.lock()
            requestCount += 1
            lock.unlock()
            if body.contains("lines 1 through 12") {
                return try StubURLProtocol.successResponse(for: request, content: chunk1)
            }
            if body.contains("lines 13 through 24") {
                // 该分片两次尝试都失败，触发本地降级
                guard let url = request.url,
                      let response = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil) else {
                    throw URLError(.badURL)
                }
                return (response, Data())
            }
            if body.contains("lines 25 through 26") {
                return try StubURLProtocol.successResponse(for: request, content: chunk3)
            }
            throw URLError(.unsupportedURL)
        }

        let receipt = try await parser.parse(layout: OCRLayout(lines: lines), currency: .usd)

        XCTAssertEqual(requestCount, 4, "失败分片重试一次：2 个成功分片 + 失败分片 2 次尝试")
        XCTAssertEqual(receipt.items.count, 24)
        XCTAssertEqual(receipt.items[0].name, "商品1")
        XCTAssertEqual(receipt.items[12].name, "ITEM13", "失败分片由本地行尾金额降级解析")
        XCTAssertEqual(receipt.items[12].amountMinor, 100)
        XCTAssertEqual(receipt.items[12].sourceLine, "ITEM13 1.00")
        XCTAssertEqual(receipt.totalMinor, 2400)
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseThrowsWhenEveryChunkFails() async throws {
        let parser = makeStubbedParser()
        var lines: [OCRLine] = []
        for index in 0..<26 {
            lines.append(OCRLine(text: "ITEM\(index + 1) 1.00", x: 0, y: 1.0 - Double(index) * 0.03, width: 1, height: 0.02))
        }
        StubURLProtocol.requestHandler = { request in
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badURL)
            }
            return (response, Data())
        }

        do {
            _ = try await parser.parse(layout: OCRLayout(lines: lines), currency: .usd)
            XCTFail("全部分片失败时应抛错")
        } catch let error as DeepSeekReceiptParserError {
            XCTAssertEqual(error, .invalidStatusCode(503))
        }
    }

    func testParseFallsBackToPlainJSONBodyWhenServerIgnoresStreaming() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "早市",
          "dateISO8601": "2026-06-07",
          "currency": "RMB",
          "items": [
            { "name": "包子", "quantity": 1, "amountMinor": 750, "line": 1 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 750,
          "unassignedAmountLines": []
        }
        """
        StubURLProtocol.requestHandler = { request in
            // 非 SSE：直接返回普通 completion JSON（服务端忽略 stream:true 的情况）
            let body = try JSONSerialization.data(withJSONObject: [
                "choices": [
                    ["message": ["content": content]]
                ]
            ])
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badURL)
            }
            return (response, body)
        }

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "包子 7.50", x: 0, y: 0.8, width: 1, height: 0.05)]),
            currency: .rmb
        )

        XCTAssertEqual(receipt.items.map(\.name), ["包子"])
        XCTAssertEqual(receipt.totalMinor, 750)
        XCTAssertEqual(receipt.items.map(\.sourceLine), ["包子 7.50"])
    }

    func testParseFillsZeroItemAmountFromReferencedRow() async throws {
        let parser = makeStubbedParser()
        let content = """
        {"merchantName": "Costco", "dateISO8601": "", "currency": "USD", "items": [
            {"name": "有机法国豆", "quantity": 1, "amountMinor": 0, "line": 1}
        ], "taxMinor": 0, "tipMinor": 0, "discountMinor": 0, "totalMinor": 849, "unassignedAmountLines": []}
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "939542 ORGFRNCHBEAN 8.49", x: 0, y: 0.8, width: 1, height: 0.05)]),
            currency: .usd
        )

        XCTAssertEqual(receipt.items.map(\.amountMinor), [849], "模型报 0 金额时以引用行的行尾金额为准")
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseToleratesSloppyModelOutput() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "早市",
          "currency": "RMB",
          "items": [
            { "name": "包子", "quantity": "1", "amountMinor": "750", "line": "1", "sourceLine": "旧字段应被忽略" },
            { "name": "豆浆", "amountMinor": 500.0, "line": 2 }
          ],
          "totalMinor": 1250
        }
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [
                OCRLine(text: "包子 7.50", x: 0, y: 0.8, width: 1, height: 0.05),
                OCRLine(text: "豆浆 5.00", x: 0, y: 0.7, width: 1, height: 0.05)
            ]),
            currency: .rmb
        )

        XCTAssertEqual(receipt.items.map(\.name), ["包子", "豆浆"])
        XCTAssertEqual(receipt.items.map(\.amountMinor), [750, 500])
        XCTAssertEqual(receipt.items.map(\.quantity), [1, 1])
        XCTAssertEqual(receipt.items.map(\.sourceLine), ["包子 7.50", "豆浆 5.00"])
        XCTAssertEqual(receipt.totalMinor, 1250)
        XCTAssertEqual(receipt.dateISO8601, "", "缺失字段回退默认值而不是解码失败")
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseForcesRequestedCurrencyOverModelOutput() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "Market",
          "dateISO8601": "2026-06-07",
          "currency": "USD",
          "items": [
            { "name": "牛奶", "quantity": 1, "amountMinor": 500, "line": 1 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 500,
          "unassignedAmountLines": []
        }
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "MILK 5.00", x: 0, y: 0, width: 1, height: 0.1)]),
            currency: .rmb
        )

        XCTAssertEqual(receipt.currency, .rmb)
    }

    func testParseRetriesWithValidationFeedbackAndUsesRepairedResult() async throws {
        let parser = makeStubbedParser()
        let invalidContent = """
        {
          "merchantName": "Campus Cafe",
          "dateISO8601": "2026-06-10",
          "currency": "USD",
          "items": [
            { "name": "Sandwich", "quantity": 1, "amountMinor": 1000, "line": 1 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 900,
          "unassignedAmountLines": []
        }
        """
        let repairedContent = """
        {
          "merchantName": "Campus Cafe",
          "dateISO8601": "2026-06-10",
          "currency": "USD",
          "items": [
            { "name": "Sandwich", "quantity": 1, "amountMinor": 900, "line": 1 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 900,
          "unassignedAmountLines": []
        }
        """
        var requestCount = 0
        StubURLProtocol.requestHandler = { request in
            requestCount += 1
            let content = requestCount == 1 ? invalidContent : repairedContent
            return try StubURLProtocol.successResponse(for: request, content: content)
        }

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "Sandwich 9.00", x: 0, y: 0, width: 1, height: 0.1)]),
            currency: .usd
        )

        XCTAssertEqual(requestCount, 2)
        XCTAssertEqual(receipt.items.map(\.amountMinor), [900])
        XCTAssertEqual(receipt.totalMinor, 900)
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseKeepsFirstResultWhenRepairDoesNotImprove() async throws {
        let parser = makeStubbedParser()
        let invalidContent = """
        {
          "merchantName": "Campus Cafe",
          "dateISO8601": "2026-06-10",
          "currency": "USD",
          "items": [
            { "name": "Sandwich", "quantity": 1, "amountMinor": 1000, "line": 1 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 900,
          "unassignedAmountLines": []
        }
        """
        var requestCount = 0
        StubURLProtocol.requestHandler = { request in
            requestCount += 1
            return try StubURLProtocol.successResponse(for: request, content: invalidContent)
        }

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "Sandwich 10.00", x: 0, y: 0, width: 1, height: 0.1)]),
            currency: .usd
        )

        XCTAssertEqual(requestCount, 2)
        XCTAssertEqual(receipt.totalMinor, 900)
        XCTAssertEqual(receipt.items.map(\.amountMinor), [1000])
    }

    func testParseAppliesCollegeStudentOffUnassignedLineWhenItResolvesTotalMismatch() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "Campus Cafe",
          "dateISO8601": "2026-06-10",
          "currency": "USD",
          "items": [
            { "name": "Sandwich", "quantity": 1, "amountMinor": 1000, "line": 1 }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 0,
          "totalMinor": 800,
          "unassignedAmountLines": ["COLLEGE STUDENT OFF -2.00"]
        }
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [OCRLine(text: "COLLEGE STUDENT OFF -2.00", x: 0, y: 0, width: 1, height: 0.1)]),
            currency: .usd
        )

        XCTAssertEqual(receipt.discountMinor, 200)
        XCTAssertEqual(receipt.unassignedAmountLines, [])
        XCTAssertEqual(receipt.items.map(\.name), ["Sandwich"])
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseNetsAmazonFreeShippingAgainstShippingHandling() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "Amazon",
          "dateISO8601": "2026-06-10",
          "currency": "USD",
          "items": [
            { "name": "蛋白粉", "quantity": 1, "amountMinor": 9635, "line": null },
            { "name": "摇摇杯", "quantity": 1, "amountMinor": 999, "line": null }
          ],
          "taxMinor": 1036,
          "tipMinor": 0,
          "discountMinor": 299,
          "totalMinor": 11670,
          "unassignedAmountLines": ["Shipping & Handling: $2.99", "Free Shipping: -$2.99"]
        }
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [
                OCRLine(text: "Shipping & Handling: $2.99", x: 0, y: 0, width: 1, height: 0.1),
                OCRLine(text: "Free Shipping: -$2.99", x: 0, y: 0.1, width: 1, height: 0.1)
            ]),
            currency: .usd
        )

        XCTAssertEqual(receipt.discountMinor, 0)
        XCTAssertEqual(receipt.tipMinor, 0)
        XCTAssertEqual(receipt.totalMinor, 11670)
        XCTAssertEqual(receipt.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    func testParseRemovesInformationalSavingsFromDiscount() async throws {
        let parser = makeStubbedParser()
        let content = """
        {
          "merchantName": "99 Ranch Market #208",
          "dateISO8601": "2026-05-05",
          "currency": "USD",
          "items": [
            { "name": "思念猪肉芹菜水饺", "quantity": 1, "amountMinor": 369, "line": null },
            { "name": "伊利巧乐兹", "quantity": 1, "amountMinor": 549, "line": null },
            { "name": "带骨猪里脊", "quantity": 1, "amountMinor": 1606, "line": null },
            { "name": "牛腱子", "quantity": 1, "amountMinor": 3947, "line": null }
          ],
          "taxMinor": 0,
          "tipMinor": 0,
          "discountMinor": 674,
          "totalMinor": 6147,
          "unassignedAmountLines": []
        }
        """
        try StubURLProtocol.stubSingleResponse(content: content)

        let receipt = try await parser.parse(
            layout: OCRLayout(lines: [
                OCRLine(text: "You Saved: $3.50", x: 0, y: 0, width: 1, height: 0.1),
                OCRLine(text: "COLLEGE STUDENT 5% OFF: -$3.24", x: 0, y: 0.1, width: 1, height: 0.1)
            ]),
            currency: .usd
        )

        XCTAssertEqual(receipt.discountMinor, 324)
        XCTAssertEqual(receipt.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(receipt), [])
    }

    private func makeStubbedParser() -> DeepSeekReceiptParser {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return DeepSeekReceiptParser(apiKey: "sk-test", session: session)
    }

    private func requestBodyJSON(from request: URLRequest) throws -> [String: Any] {
        let bodyData = try XCTUnwrap(request.httpBody)
        let json = try JSONSerialization.jsonObject(with: bodyData)
        return try XCTUnwrap(json as? [String: Any])
    }

    private func userPrompt(from request: URLRequest) throws -> String {
        let body = try requestBodyJSON(from: request)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        let userContents = messages.filter { $0["role"] == "user" }
        return try XCTUnwrap(userContents.first?["content"])
    }
}

private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func stubSingleResponse(content: String) throws {
        requestHandler = { request in
            try successResponse(for: request, content: content)
        }
    }

    static func bodyString(of request: URLRequest) -> String {
        if let body = request.httpBody {
            return String(decoding: body, as: UTF8.self)
        }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return String(decoding: data, as: UTF8.self)
    }

    // Streams the content as two SSE delta chunks to exercise accumulation.
    static func successResponse(for request: URLRequest, content: String) throws -> (HTTPURLResponse, Data) {
        let midpoint = content.index(content.startIndex, offsetBy: content.count / 2)
        var sse = ""
        for chunk in [String(content[..<midpoint]), String(content[midpoint...])] where !chunk.isEmpty {
            let payload = try JSONSerialization.data(withJSONObject: [
                "choices": [
                    ["delta": ["content": chunk]]
                ]
            ])
            sse += "data: " + String(decoding: payload, as: UTF8.self) + "\n\n"
        }
        sse += "data: [DONE]\n\n"

        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (response, Data(sse.utf8))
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
