import UIKit
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

@MainActor
final class RecordViewModelTests: XCTestCase {
    func testWeChatEnrollmentOverThePinnedLocalTLSConnection() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let origin = env["FISH_TEST_ORIGIN"], let pin = env["FISH_TEST_PIN"] else {
            throw XCTSkip("The CI LAN peer is required for this simulator integration test.")
        }
        let claim = FishClaim(origin: origin, pin: pin, claim: String(repeating: "a", count: 64), code: "31400112233", expires: 0)
        let placeholder = String(repeating: "0", count: 64)
        let client = FishReceiptClient(pairing: try FishPairing(origin + "#" + pin + "." + placeholder))
        let window = try await client.pair("window")
        XCTAssertEqual(window.open, true)
        _ = try await client.pair("register", ["tag":"314", "claim":claim.claim])
        let challenge = try await client.pair("exchange", ["claim":claim.claim])
        XCTAssertEqual(challenge.proof, claim.proof("fish"))
        let grant = try await client.pair("exchange", ["claim":claim.claim, "proof":claim.proof("phone")])
        let token = try XCTUnwrap(grant.token)
        let authorized = FishReceiptClient(pairing: try FishPairing(origin + "#" + pin + "." + token))
        try await authorized.available()
        let wrong = FishReceiptClient(pairing: try FishPairing(origin + "#" + placeholder + "." + token))
        do { try await wrong.available(); XCTFail("A different certificate must not receive the bearer.") }
        catch { }
    }
    func testWeChatPairingProofUsesSameRolesAndFingerprintAsTheFish() {
        let claim = FishClaim(origin: "https://192.168.1.10:3093", pin: String(repeating: "b", count: 64),
                              claim: String(repeating: "a", count: 64), code: "31400112233", expires: 0)
        XCTAssertEqual(claim.shownCode, "314 0011 2233")
        XCTAssertEqual(claim.proof("fish"), "a5a19d9bb7e076f3493a7e6d293f0ab5b4011a6a74a34e42117d7f9e6ebe163c")
        XCTAssertEqual(claim.proof("phone"), "d5d8dd0aa88438b2cba9225704e721abc161321c60ef221c51cd46aa09410e73")
        XCTAssertTrue((Bundle.main.infoDictionary?["NSBonjourServices"] as? [String])?.contains("_splitslip._tcp") == true)
    }
    func testPairedComputerReceivesPhotoWithoutRunningPhoneOCROrRequiringADeepSeekKey() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let computer = TestFishComputer(receipt: sampleParsedReceipt)
        let vm = RecordViewModel(desktopClient: { computer }, ocrService: ocr, apiKeyStore: StubAPIKeyStore(apiKey: nil))
        await vm.process(image: makeTestImage())
        XCTAssertEqual(ocr.recognizeCallCount, 0)
        XCTAssertNil(vm.parsedReceipt)
        XCTAssertTrue(vm.canUsePhoneInstead)
        await vm.collectDesktop(savedRevisions: [:])
        XCTAssertEqual(vm.parsedReceipt, sampleParsedReceipt)
        XCTAssertEqual(vm.receiptIdentity, vm.desktopTicket?.id)
        XCTAssertNil(vm.errorMessage)
    }

    func testChangedDesktopRevisionAfterLedgerSaveRequiresAnExplicitChoice() async throws {
        let computer = TestFishComputer(receipt: sampleParsedReceipt)
        let vm = RecordViewModel(desktopClient: { computer })
        await vm.process(image: makeTestImage())
        let id = try XCTUnwrap(vm.receiptIdentity)
        await vm.collectDesktop(savedRevisions: [id: 9])
        XCTAssertEqual(vm.revisedSavedTicket?.id, id)
        XCTAssertNil(vm.parsedReceipt)
        await vm.keepSavedVersion()
        XCTAssertNil(vm.revisedSavedTicket)
    }

    func testUnreachableComputerRunsExistingPhoneOCRAndAllowsOfflineManualReview() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let computer = TestFishComputer(receipt: sampleParsedReceipt, offline: true)
        let vm = RecordViewModel(desktopClient: { computer }, ocrService: ocr, apiKeyStore: StubAPIKeyStore(apiKey: nil))
        await vm.process(image: makeTestImage())
        XCTAssertEqual(ocr.recognizeCallCount, 1)
        XCTAssertTrue(vm.canRetryParse)
        vm.reviewPhoneOCRManually()
        XCTAssertEqual(vm.parsedReceipt?.unassignedAmountLines, ["MILK 5.00"])
        XCTAssertTrue(vm.parsedReceipt?.items.isEmpty == true)
    }

    func testPairedHostMustBePrivateHTTPSWithACompletePinAndToken() throws {
        let hex = String(repeating: "a", count: 64)
        let fragment = "#" + hex + "." + hex
        XCTAssertEqual(try FishPairing("https://192.168.1.10:3093" + fragment).base.absoluteString, "https://192.168.1.10:3093")
        for origin in ["http://192.168.1.10:3093", "https://example.org:3093", "https://192.168.1.10:3093/path"] {
            XCTAssertThrowsError(try FishPairing(origin + fragment))
        }
        XCTAssertThrowsError(try FishPairing("https://192.168.1.10:3093#bad"))
    }
    func testInitialSelectedCurrencyUsesInjectedDefaultCurrency() {
        let viewModel = RecordViewModel(selectedCurrency: .rmb)

        XCTAssertEqual(viewModel.selectedCurrency, .rmb)
    }

    func testMissingAPIKeyAfterOCRShowsSettingsMessageAndStopsProcessing() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: nil)
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(ocr.recognizeCallCount, 1)
        XCTAssertEqual(viewModel.errorMessage, "请先在设置中填写 DeepSeek API Key。OCR 结果已保留，可重试")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertTrue(viewModel.canRetryParse)
    }

    func testOCRFailureShowsRecognitionFailureAndStopsProcessing() async {
        let ocr = StubReceiptOCRService(result: .failure(TestError.expected))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "识别失败，请重试或手动录入")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertFalse(viewModel.canRetryParse)
    }

    func testSuccessfulOCRWithAPIKeyParsesReceiptAndKeepsSelectedCurrency() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { apiKey, layout, currency in
            XCTAssertEqual(apiKey, "sk-test")
            XCTAssertEqual(layout, self.sampleLayout)
            XCTAssertEqual(currency, .rmb)
            return self.sampleParsedReceipt
        }
        viewModel.selectedCurrency = .rmb

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.selectedCurrency, .rmb)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).merchantName, "早市")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertFalse(viewModel.canRetryParse)
    }

    func testParseAppliesItemNameTranslatorToParsedReceipt() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let englishReceipt = ParsedReceipt(
            merchantName: "99 Ranch",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [ParsedReceiptItem(name: "SYNEAR DUMPLING", quantity: 1, amountMinor: 369, sourceLine: "SYNEAR DUMPLING $3.69")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 369,
            unassignedAmountLines: []
        )
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in englishReceipt },
            receiptItemNamesTranslator: { apiKey, receipt in
                XCTAssertEqual(apiKey, "sk-test")
                var translated = receipt
                translated.items[0].name = "思念水饺"
                return translated
            }
        )

        await viewModel.process(image: makeTestImage())

        let parsed = try XCTUnwrap(viewModel.parsedReceipt)
        XCTAssertEqual(parsed.items.map(\.name), ["思念水饺"])
        XCTAssertEqual(parsed.items.map(\.sourceLine), ["SYNEAR DUMPLING $3.69"])
        XCTAssertNil(viewModel.errorMessage)
    }

    func testBalancedCleanReceiptSkipsVisionCorrection() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let visionCalls = CallCounter()
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in self.sampleParsedReceipt },
            deepSeekReceiptVisionCorrector: { _, _, _, receipt, _ in
                await visionCalls.increment()
                return receipt
            },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in ReceiptCategoryGuess(category: .groceries, source: .merchantRule) }
        )

        await viewModel.process(image: makeTestImage())

        let callCount = await visionCalls.count
        XCTAssertEqual(callCount, 0)
        let parsed = try XCTUnwrap(viewModel.parsedReceipt)
        XCTAssertEqual(parsed.items, sampleParsedReceipt.items)
        XCTAssertEqual(parsed.totalMinor, sampleParsedReceipt.totalMinor)
    }

    func testMismatchEscalatesToVisionAndUsesImprovedResult() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let expectedLayout = sampleLayout
        let textReceipt = ParsedReceipt(
            merchantName: "Great Wall",
            dateISO8601: "",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 300, sourceLine: "MILK 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: []
        )
        let corrected: ParsedReceipt = {
            var value = textReceipt
            value.items[0].amountMinor = 500
            return value
        }()
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in textReceipt },
            deepSeekReceiptVisionCorrector: { apiKey, layout, currency, previous, jpegData in
                XCTAssertEqual(apiKey, "sk-test")
                XCTAssertEqual(layout, expectedLayout)
                XCTAssertEqual(currency, .usd)
                XCTAssertEqual(previous, textReceipt)
                XCTAssertFalse(jpegData.isEmpty)
                return corrected
            },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in ReceiptCategoryGuess(category: .groceries, source: .merchantRule) }
        )

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).items.map(\.amountMinor), [500])
    }

    func testVisionFailureFallsBackToTextReceipt() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let textReceipt: ParsedReceipt = {
            var value = sampleParsedReceipt
            value.totalMinor = 900
            return value
        }()
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in textReceipt },
            deepSeekReceiptVisionCorrector: { _, _, _, _, _ in throw URLError(.timedOut) },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in ReceiptCategoryGuess(category: .groceries, source: .merchantRule) }
        )

        await viewModel.process(image: makeTestImage())

        XCTAssertNil(viewModel.errorMessage)
        let parsed = try XCTUnwrap(viewModel.parsedReceipt)
        XCTAssertEqual(parsed.items, textReceipt.items)
        XCTAssertEqual(parsed.totalMinor, textReceipt.totalMinor)
    }

    /// 本地词表命中时，一个网络分类任务都不该起。
    func testLocalCategoryHitSkipsTheRemoteClassifier() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let remoteCalls = CallCounter()
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in self.sampleParsedReceipt },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in ReceiptCategoryGuess(category: .groceries, source: .merchantRule) },
            remoteCategoryResolver: { _, _ in
                await remoteCalls.increment()
                return .dining
            }
        )

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).category, .groceries)
        let calls = await remoteCalls.count
        XCTAssertEqual(calls, 0)
    }

    /// 靠商品名蒙出来的分类不够硬：照样问模型，模型有话说就听模型的。
    /// 否则一碗牛肉面会被生鲜词表判成"生鲜日用"，还把模型兜底彻底堵死。
    func testWeakItemVoteGuessStillAsksTheModel() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in self.sampleParsedReceipt },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in ReceiptCategoryGuess(category: .groceries, source: .itemVote) },
            remoteCategoryResolver: { _, _ in .dining }
        )

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).category, .dining)
    }

    /// 模型没话说时，退回本地那个弱猜测总比留空强。
    func testWeakGuessIsKeptWhenTheModelDeclines() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in self.sampleParsedReceipt },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in ReceiptCategoryGuess(category: .groceries, source: .itemVote) },
            remoteCategoryResolver: { _, _ in nil }
        )

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).category, .groceries)
    }

    /// 上一张还在识别时又拍一张：直接挡住，别让两条流程交叉写同一批状态。
    func testProcessIsNotReentrant() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let image = makeTestImage()
        var pending: RecordViewModel?
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            // 解析还在进行中，这一发应该被重入守卫直接挡回去
            await pending?.process(image: image)
            return self.sampleParsedReceipt
        }
        pending = viewModel

        await viewModel.process(image: image)

        XCTAssertEqual(ocr.recognizeCallCount, 1, "重入的那一发不该再跑一次 OCR")
    }

    /// 本地落空才问模型，答案要落到校对页的分类上。
    func testLocalCategoryMissFallsBackToTheRemoteClassifier() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in self.sampleParsedReceipt },
            receiptItemNamesTranslator: { _, receipt in receipt },
            localCategoryResolver: { _, _ in nil },
            remoteCategoryResolver: { _, _ in .dining }
        )

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).category, .dining)
    }

    /// 分类失败不影响翻译，也不该产生任何错误提示——它只是少填一个下拉框。
    func testCategoryFailureLeavesTheRestOfTheReceiptIntact() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in self.sampleParsedReceipt },
            receiptItemNamesTranslator: { _, receipt in
                var translated = receipt
                translated.items[0].name = "翻译过的名字"
                return translated
            },
            localCategoryResolver: { _, _ in nil },
            remoteCategoryResolver: { _, _ in nil }
        )

        await viewModel.process(image: makeTestImage())

        let parsed = try XCTUnwrap(viewModel.parsedReceipt)
        XCTAssertNil(parsed.category)
        XCTAssertEqual(parsed.items.map(\.name), ["翻译过的名字"])
        XCTAssertNil(viewModel.errorMessage)
    }

    func testParseFailureMessagesSurfaceUnderlyingCause() async {
        let cases: [(Error, String)] = [
            (DeepSeekReceiptParserError.invalidStatusCode(400), "DeepSeek 拒绝了请求（状态码 400）。OCR 结果已保留，可重试"),
            (DeepSeekReceiptParserError.missingContent, "DeepSeek 返回了空结果，请重试。OCR 结果已保留"),
            (DecodingError.dataCorrupted(DecodingError.Context(codingPath: [], debugDescription: "bad json")),
             "DeepSeek 返回的内容格式无法解析，请重试。OCR 结果已保留")
        ]

        for (thrownError, expectedMessage) in cases {
            let ocr = StubReceiptOCRService(result: .success(sampleLayout))
            let keyStore = StubAPIKeyStore(apiKey: "sk-test")
            let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
                throw thrownError
            }

            await viewModel.process(image: makeTestImage())

            XCTAssertEqual(viewModel.errorMessage, expectedMessage)
        }
    }

    func testAPIKeyStoreFailureShowsSettingsFailureMessage() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test", loadError: TestError.expected)
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "读取 API Key 失败，请到设置中重新保存。OCR 结果已保留，可重试")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertTrue(viewModel.canRetryParse)
    }

    func testDeepSeekParseFailureShowsParseFailureMessageAndKeepsLayoutForRetry() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            throw TestError.expected
        }

        await viewModel.process(image: makeTestImage())

        let message = try XCTUnwrap(viewModel.errorMessage)
        XCTAssertTrue(message.hasPrefix("DeepSeek 解析失败："), "兜底文案带上底层错误描述便于定位，实际：\(message)")
        XCTAssertTrue(message.hasSuffix("OCR 结果已保留，可重试"))
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertTrue(viewModel.canRetryParse)
        XCTAssertEqual(viewModel.pendingOCRLayout, sampleLayout)
    }

    func testRetryParseReusesPendingLayoutWithoutRerunningOCR() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        var shouldFail = true
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, layout, _ in
            if shouldFail {
                throw TestError.expected
            }
            XCTAssertEqual(layout, self.sampleLayout)
            return self.sampleParsedReceipt
        }

        await viewModel.process(image: makeTestImage())
        XCTAssertTrue(viewModel.canRetryParse)

        shouldFail = false
        await viewModel.retryParse()

        XCTAssertEqual(ocr.recognizeCallCount, 1)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).merchantName, "早市")
        XCTAssertFalse(viewModel.canRetryParse)
        XCTAssertNil(viewModel.pendingOCRLayout)
    }

    func testRetryParseWithoutPendingLayoutDoesNothing() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        var parserCallCount = 0
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            parserCallCount += 1
            return self.sampleParsedReceipt
        }

        await viewModel.retryParse()

        XCTAssertEqual(parserCallCount, 0)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testResetAfterReceiptSavedClearsDraftState() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            self.sampleParsedReceipt
        }

        await viewModel.process(image: makeTestImage())
        XCTAssertNotNil(viewModel.parsedReceipt)

        viewModel.resetAfterReceiptSaved()

        XCTAssertNil(viewModel.parsedReceipt)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.pendingOCRLayout)
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertFalse(viewModel.canRetryParse)
    }

    func testInvalidImageDataShowsReadFailureAndDoesNotRunOCR() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(imageData: Data("not an image".utf8))

        XCTAssertEqual(ocr.recognizeCallCount, 0)
        XCTAssertEqual(viewModel.errorMessage, "图片读取失败，请重试或手动录入")
        XCTAssertFalse(viewModel.isProcessing)
    }

    private var sampleLayout: OCRLayout {
        OCRLayout(lines: [
            OCRLine(text: "MILK 5.00", x: 0.1, y: 0.8, width: 0.4, height: 0.04)
        ])
    }

    private var sampleParsedReceipt: ParsedReceipt {
        ParsedReceipt(
            merchantName: "早市",
            dateISO8601: "2026-06-07",
            currency: .rmb,
            items: [
                ParsedReceiptItem(name: "包子", quantity: 1, amountMinor: 750, sourceLine: "包子 7.50")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 750,
            unassignedAmountLines: []
        )
    }

    private func makeTestImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }
}

// MARK: - 小票自动分类

@MainActor
final class ReceiptCategoryResolverTests: XCTestCase {
    private func receipt(_ merchant: String, items: [(String, Int)] = [("套餐 A", 2_400)]) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: merchant,
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: items.map { ParsedReceiptItem(name: $0.0, quantity: 1, amountMinor: $0.1, sourceLine: $0.0) },
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: items.reduce(0) { $0 + $1.1 },
            unassignedAmountLines: []
        )
    }

    private func makeResolver(
        verdict: ReceiptCategoryVerdict? = nil,
        memory: StubMerchantCategoryMemory = StubMerchantCategoryMemory()
    ) -> (ReceiptCategoryResolver, StubCategoryClassifier, StubMerchantCategoryMemory) {
        let classifier = StubCategoryClassifier(verdict: verdict)
        return (ReceiptCategoryResolver(classifier: classifier, memory: memory), classifier, memory)
    }

    /// 本地词表命中就不该产生任何网络任务——这是"常去的店永远免费"的结构保证。
    func testLocalRulesAnswerWithoutTouchingTheNetwork() {
        let (resolver, classifier, _) = makeResolver()

        let guess = resolver.localCategory(for: receipt("Costco Wholesale #1063"))

        XCTAssertEqual(guess?.category, .groceries)
        XCTAssertEqual(guess?.source, .merchantRule)
        XCTAssertEqual(classifier.callCount, 0)
    }

    /// 用户亲手选过的分类压过词表：他说 Target 是居家就是居家。
    func testUserMemoryBeatsTheKeywordTable() {
        let memory = StubMerchantCategoryMemory()
        memory.remember(.home, forMerchantKey: ReceiptCategoryRules.merchantKey("Target"), source: .user)
        let (resolver, _, _) = makeResolver(memory: memory)

        let guess = resolver.localCategory(for: receipt("Target T-2871"))

        XCTAssertEqual(guess?.category, .home)
        XCTAssertEqual(guess?.source, .user)
    }

    func testModelMemoryAnswersAfterTheKeywordTableMisses() {
        let memory = StubMerchantCategoryMemory()
        memory.remember(.dining, forMerchantKey: ReceiptCategoryRules.merchantKey("张三面馆"), source: .model)
        let (resolver, classifier, _) = makeResolver(memory: memory)

        let guess = resolver.localCategory(for: receipt("张三面馆", items: [("A 套餐", 2_400)]))

        XCTAssertEqual(guess?.category, .dining)
        XCTAssertEqual(classifier.callCount, 0, "问过一次的店不该再问第二次")
    }

    /// 长尾商家（名字里没有任何品类词）才是模型该出场的地方。
    func testUnknownMerchantFallsThroughToTheModel() async {
        let unknown = receipt("Kiyomi", items: [("A 套餐", 2_400)])
        let (resolver, classifier, _) = makeResolver(
            verdict: ReceiptCategoryVerdict(category: .dining, confidence: 0.95, evidence: "Kiyomi")
        )

        XCTAssertNil(resolver.localCategory(for: unknown))
        let category = await resolver.remoteCategory(for: unknown)

        XCTAssertEqual(category, .dining)
        XCTAssertEqual(classifier.callCount, 1)
    }

    /// 低置信度的答案宁可丢掉：nil 和 .other 在统计里等价，塞一个可能错的桶进去
    /// 才是净损失。
    func testLowConfidenceVerdictIsDiscarded() async {
        let (resolver, _, memory) = makeResolver(
            verdict: ReceiptCategoryVerdict(category: .groceries, confidence: 0.4, evidence: "MISC MDSE")
        )

        let category = await resolver.remoteCategory(for: receipt("未知", items: [("MISC MDSE", 2_310)]))

        XCTAssertNil(category)
        XCTAssertTrue(memory.entries.isEmpty)
    }

    /// 只有"绑在商家上"的笃定结论才缓存：同一个 Costco 这次买菜下次买轮胎，
    /// 按篮子得出的结论缓存下来就是错的。
    func testOnlyMerchantBoundVerdictsAreCached() async {
        let (basketResolver, _, basketMemory) = makeResolver(
            verdict: ReceiptCategoryVerdict(category: .transport, confidence: 0.95, evidence: "MICHELIN TIRE")
        )
        _ = await basketResolver.remoteCategory(for: receipt("Costco", items: [("MICHELIN TIRE", 61_240)]))
        XCTAssertTrue(basketMemory.entries.isEmpty, "按商品篮子得出的结论不该被缓存")

        let (merchantResolver, _, merchantMemory) = makeResolver(
            verdict: ReceiptCategoryVerdict(category: .dining, confidence: 0.95, evidence: "Kiyomi")
        )
        _ = await merchantResolver.remoteCategory(for: receipt("Kiyomi"))
        XCTAssertEqual(merchantMemory.entries[ReceiptCategoryRules.merchantKey("Kiyomi")]?.category, .dining)
    }

    /// 模型答 other 当作"没意见"：它拿不准时最爱吐 other，一次就能把词表判对的
    /// 结果擦掉。
    func testModelOtherIsTreatedAsNoOpinion() async {
        let (resolver, _, _) = makeResolver(
            verdict: ReceiptCategoryVerdict(category: .other, confidence: 0.95, evidence: "x")
        )
        let category = await resolver.remoteCategory(for: receipt("某店"))
        XCTAssertNil(category)
    }

    /// 分类失败绝不能冒泡成错误——它只是少填一个下拉框。
    func testClassifierFailureIsSwallowed() async {
        let classifier = StubCategoryClassifier(verdict: nil, error: TestError.expected)
        let resolver = ReceiptCategoryResolver(classifier: classifier, memory: StubMerchantCategoryMemory())

        let category = await resolver.remoteCategory(for: receipt("某店"))

        XCTAssertNil(category)
    }

    /// 用户亲手选的分类记成这家店的事实。
    func testUserChoiceIsRemembered() {
        let (resolver, _, memory) = makeResolver()

        resolver.rememberUserChoice(.home, merchantName: "Target T-2871")

        let entry = memory.entries[ReceiptCategoryRules.merchantKey("Target")]
        XCTAssertEqual(entry?.category, .home)
        XCTAssertEqual(entry?.source, .user)
    }

    /// 选"其他"＝"别再替我猜这家店"：把已有记忆删掉，而不是记一条 .other
    /// （各层都把 .other 当"没意见"，记下来会让这家店永久冻死在错的分类上）。
    func testChoosingOtherForgetsTheMerchant() {
        let memory = StubMerchantCategoryMemory()
        let key = ReceiptCategoryRules.merchantKey("Costco")
        memory.remember(.dining, forMerchantKey: key, source: .model)
        let (resolver, _, _) = makeResolver(memory: memory)

        resolver.rememberUserChoice(.other, merchantName: "Costco")

        XCTAssertNil(memory.entries[key], "用户说了别猜，就得真的忘掉")
    }

    func testEmptyMerchantNameIsNeverRemembered() {
        let (resolver, _, memory) = makeResolver()
        resolver.rememberUserChoice(.groceries, merchantName: "   ")
        XCTAssertTrue(memory.entries.isEmpty)
    }

    /// 商品名蒙出来的判据不该盖住"问过一次的模型答案"，否则这家店的缓存永远查不到，
    /// 每张票都要重新问一次模型。
    func testRememberedModelAnswerBeatsAWeakItemVote() {
        let memory = StubMerchantCategoryMemory()
        memory.remember(.dining, forMerchantKey: ReceiptCategoryRules.merchantKey("Kiyomi"), source: .model)
        let (resolver, classifier, _) = makeResolver(memory: memory)

        let guess = resolver.localCategory(for: receipt("Kiyomi", items: [("SALMON SASHIMI", 1_800), ("TUNA ROLL", 1_400)]))

        XCTAssertEqual(guess?.category, .dining)
        XCTAssertEqual(guess?.source, .model)
        XCTAssertEqual(classifier.callCount, 0)
    }

    func testModelNeverOverwritesAUserChoice() {
        let memory = StubMerchantCategoryMemory()
        let key = ReceiptCategoryRules.merchantKey("Target")
        memory.remember(.home, forMerchantKey: key, source: .user)

        memory.remember(.groceries, forMerchantKey: key, source: .model)

        XCTAssertEqual(memory.entries[key]?.category, .home)
    }

    /// 喂给模型的 user prompt：商品按金额降序（占比法只关心大头，截断才安全）。
    func testUserPromptSortsItemsByAmountDescending() {
        let classifier = DeepSeekReceiptCategoryClassifier(apiKey: "sk-test")
        _ = classifier
        let prompt = DeepSeekReceiptCategoryClassifier.userPrompt(
            for: receipt("Costco", items: [("小件", 199), ("轮胎", 61_240), ("鸡蛋", 899)])
        )

        let lines = prompt.split(separator: "\n").map(String.init)
        XCTAssertTrue(prompt.contains("商家：Costco"))
        XCTAssertEqual(lines.last, "小件 | 1.99")
        XCTAssertTrue(lines.contains("轮胎 | 612.40"))
        XCTAssertLessThan(
            prompt.range(of: "轮胎")!.lowerBound,
            prompt.range(of: "鸡蛋")!.lowerBound,
            "金额大的排前面"
        )
    }

    func testUserPromptHandlesEmptyMerchantAndItems() {
        let prompt = DeepSeekReceiptCategoryClassifier.userPrompt(for: receipt("", items: []))
        XCTAssertTrue(prompt.contains("商家：未知"))
        XCTAssertTrue(prompt.contains("（无商品行）"))
    }
}

private final class StubCategoryClassifier: ReceiptCategoryClassifying, @unchecked Sendable {
    private let verdict: ReceiptCategoryVerdict?
    private let error: Error?
    private(set) var callCount = 0

    init(verdict: ReceiptCategoryVerdict?, error: Error? = nil) {
        self.verdict = verdict
        self.error = error
    }

    func classify(receipt: ParsedReceipt) async throws -> ReceiptCategoryVerdict? {
        callCount += 1
        if let error { throw error }
        return verdict
    }
}

private final class StubMerchantCategoryMemory: MerchantCategoryMemorizing, @unchecked Sendable {
    private(set) var entries: [String: (category: ReceiptCategory, source: ReceiptCategorySource)] = [:]

    func category(forMerchantKey key: String) -> (category: ReceiptCategory, source: ReceiptCategorySource)? {
        entries[key]
    }

    func remember(_ category: ReceiptCategory, forMerchantKey key: String, source: ReceiptCategorySource) {
        if let existing = entries[key], existing.source == .user, source != .user { return }
        entries[key] = (category, source)
    }

    func forget(merchantKey key: String) {
        entries.removeValue(forKey: key)
    }
}

/// 计数器要跨越 @Sendable 闭包边界，用 actor 而不是可变捕获。
private actor CallCounter {
    private(set) var count = 0

    func increment() {
        count += 1
    }
}

private enum TestError: Error {
    case expected
}

private actor TestFishComputer: FishReceiptComputing {
    let receipt: ParsedReceipt
    let offline: Bool
    private var lastID: UUID?
    init(receipt: ParsedReceipt, offline: Bool = false) { self.receipt = receipt; self.offline = offline }
    func available() async throws { if offline { throw FishReceiptError.unavailable } }
    func submit(photo: Data, currency: Currency, id: UUID) async throws -> FishTicket {
        guard !photo.isEmpty else { throw FishReceiptError.invalidDraft }
        lastID = id
        return FishTicket(id: id, source: "iphone", state: "queued", revision: 0, receipt: nil)
    }
    func ticket(_ id: UUID) async throws -> FishTicket {
        FishTicket(id: id, source: "iphone", state: "ready", revision: 1, receipt: receipt)
    }
    func inbox() async throws -> [FishTicket] {
        guard let id = lastID else { return [] }
        return [try await ticket(id)]
    }
    func acknowledge(_ ticket: FishTicket) async throws {}
}

private final class StubReceiptOCRService: ReceiptOCRServicing, @unchecked Sendable {
    private let result: Result<OCRLayout, Error>
    private(set) var recognizeCallCount = 0

    init(result: Result<OCRLayout, Error>) {
        self.result = result
    }

    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        recognizeCallCount += 1
        return try result.get()
    }
}

private final class StubAPIKeyStore: APIKeyStoring {
    private let apiKey: String?
    private let loadError: Error?

    init(apiKey: String?, loadError: Error? = nil) {
        self.apiKey = apiKey
        self.loadError = loadError
    }

    func loadAPIKey() throws -> String? {
        if let loadError {
            throw loadError
        }
        return apiKey
    }

    func saveAPIKey(_ value: String) throws {}
}
