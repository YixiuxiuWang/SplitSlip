import Foundation
import Observation
import ReceiptSplitterCore
import UIKit

protocol AppSettingsStoring {
    func loadDefaultCurrency() -> Currency
    func saveDefaultCurrency(_ currency: Currency)
    func loadDefaultPayerId() -> UUID?
    func saveDefaultPayerId(_ personId: UUID?)
    /// Monthly spend budget in minor units for a currency, or nil if unset.
    func loadMonthlyBudgetMinor(for currency: Currency) -> Int?
    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency)
}

struct UserDefaultsAppSettingsStore: AppSettingsStoring {
    private let defaultCurrencyKey: String
    private let defaultPayerKey: String
    private let monthlyBudgetKeyPrefix: String
    private let userDefaults: UserDefaults

    init(
        defaultCurrencyKey: String = "receipt-splitter.settings.default-currency",
        defaultPayerKey: String = "receipt-splitter.settings.default-payer",
        monthlyBudgetKeyPrefix: String = "receipt-splitter.settings.monthly-budget.",
        userDefaults: UserDefaults = .standard
    ) {
        self.defaultCurrencyKey = defaultCurrencyKey
        self.defaultPayerKey = defaultPayerKey
        self.monthlyBudgetKeyPrefix = monthlyBudgetKeyPrefix
        self.userDefaults = userDefaults
    }

    func loadMonthlyBudgetMinor(for currency: Currency) -> Int? {
        let key = monthlyBudgetKeyPrefix + currency.rawValue
        guard userDefaults.object(forKey: key) != nil else { return nil }
        let value = userDefaults.integer(forKey: key)
        return value > 0 ? value : nil
    }

    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency) {
        let key = monthlyBudgetKeyPrefix + currency.rawValue
        if let minorUnits, minorUnits > 0 {
            userDefaults.set(minorUnits, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
    }

    func loadDefaultCurrency() -> Currency {
        guard let rawValue = userDefaults.string(forKey: defaultCurrencyKey),
              let currency = Currency(rawValue: rawValue) else {
            return .usd
        }
        return currency
    }

    func saveDefaultCurrency(_ currency: Currency) {
        userDefaults.set(currency.rawValue, forKey: defaultCurrencyKey)
    }

    func loadDefaultPayerId() -> UUID? {
        guard let rawValue = userDefaults.string(forKey: defaultPayerKey) else { return nil }
        return UUID(uuidString: rawValue)
    }

    func saveDefaultPayerId(_ personId: UUID?) {
        if let personId {
            userDefaults.set(personId.uuidString, forKey: defaultPayerKey)
        } else {
            userDefaults.removeObject(forKey: defaultPayerKey)
        }
    }
}

enum ConnectionTestState: Equatable, Sendable {
    case idle
    case testing
    case success(latencySeconds: Double)
    case failure(message: String)
}

typealias DeepSeekConnectionTesting = @Sendable (String) async -> Result<DeepSeekConnectionTestSuccess, DeepSeekConnectionTestFailure>
typealias ReceiptVisionComparisonRunning = @Sendable (String, Data, Currency) async throws -> ReceiptVisionComparisonResult

struct ReceiptVisionComparisonResult: Identifiable, Sendable {
    let id = UUID()
    let textOnlyJSON: String
    let visionJSON: String?
    let visionFailure: String?
}

@MainActor
@Observable
final class SettingsViewModel {
    var apiKey = ""
    private(set) var defaultCurrency: Currency
    private(set) var defaultPayerId: UUID?
    private(set) var monthlyBudgetsMinor: [Currency: Int]
    private(set) var connectionTestState: ConnectionTestState = .idle
    private(set) var isRunningVisionComparison = false
    private(set) var visionComparisonResult: ReceiptVisionComparisonResult?
    private(set) var visionComparisonError: String?
    private let apiKeyStore: APIKeyStoring
    private let settingsStore: AppSettingsStoring
    private let connectionTester: DeepSeekConnectionTesting
    private let visionComparisonRunner: ReceiptVisionComparisonRunning

    init(
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        settingsStore: AppSettingsStoring = UserDefaultsAppSettingsStore(),
        connectionTester: @escaping DeepSeekConnectionTesting = { apiKey in
            await DeepSeekConnectionTester(apiKey: apiKey).runTest()
        },
        visionComparisonRunner: @escaping ReceiptVisionComparisonRunning = { apiKey, imageData, currency in
            guard let image = UIImage(data: imageData) else {
                throw ReceiptVisionComparisonError.invalidImage
            }
            let ocrService = MLKitReceiptOCRService()
            let layout = try await ocrService.recognizeReceipt(in: image)
            let parser = DeepSeekReceiptParser(apiKey: apiKey)
            let textReceipt = try await parser.parse(layout: layout, currency: currency)
            let textJSON = try SettingsViewModel.prettyJSON(textReceipt)
            guard let jpegData = ReceiptVisionImageCompressor.jpegData(from: image) else {
                throw ReceiptVisionComparisonError.imageCompressionFailed
            }
            do {
                let visionReceipt = try await parser.correctUsingVision(
                    layout: layout,
                    currency: currency,
                    previousReceipt: textReceipt,
                    jpegData: jpegData
                )
                return ReceiptVisionComparisonResult(
                    textOnlyJSON: textJSON,
                    visionJSON: try SettingsViewModel.prettyJSON(visionReceipt),
                    visionFailure: nil
                )
            } catch {
                // The diagnostic still shows the text baseline when the real
                // vision endpoint fails, mirroring the production fallback.
                return ReceiptVisionComparisonResult(
                    textOnlyJSON: textJSON,
                    visionJSON: nil,
                    visionFailure: String(describing: error)
                )
            }
        }
    ) {
        self.apiKeyStore = apiKeyStore
        self.settingsStore = settingsStore
        self.connectionTester = connectionTester
        self.visionComparisonRunner = visionComparisonRunner
        self.apiKey = (try? apiKeyStore.loadAPIKey()) ?? ""
        self.defaultCurrency = settingsStore.loadDefaultCurrency()
        self.defaultPayerId = settingsStore.loadDefaultPayerId()
        self.monthlyBudgetsMinor = Dictionary(
            uniqueKeysWithValues: Currency.allCases.compactMap { currency in
                settingsStore.loadMonthlyBudgetMinor(for: currency).map { (currency, $0) }
            }
        )
    }

    func monthlyBudgetMinor(for currency: Currency) -> Int? {
        monthlyBudgetsMinor[currency]
    }

    func updateMonthlyBudget(_ minorUnits: Int?, for currency: Currency) {
        if let minorUnits, minorUnits > 0 {
            monthlyBudgetsMinor[currency] = minorUnits
        } else {
            monthlyBudgetsMinor[currency] = nil
        }
        settingsStore.saveMonthlyBudgetMinor(minorUnits, for: currency)
    }

    func saveAPIKey() throws {
        try apiKeyStore.saveAPIKey(apiKey)
    }

    func testConnection() async {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            connectionTestState = .failure(message: "请先填写 API Key")
            return
        }
        guard connectionTestState != .testing else { return }

        connectionTestState = .testing
        switch await connectionTester(trimmedKey) {
        case let .success(result):
            connectionTestState = .success(latencySeconds: result.latencySeconds)
        case let .failure(failure):
            connectionTestState = .failure(message: failure.message)
        }
    }

    func runVisionComparison(imageData: Data) async {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            visionComparisonError = "请先填写并保存 API Key"
            return
        }
        guard !isRunningVisionComparison else { return }

        isRunningVisionComparison = true
        visionComparisonError = nil
        visionComparisonResult = nil
        defer { isRunningVisionComparison = false }
        do {
            visionComparisonResult = try await visionComparisonRunner(
                trimmedKey,
                imageData,
                defaultCurrency
            )
        } catch {
            visionComparisonError = "对照失败：\(String(describing: error))"
        }
    }

    func clearVisionComparison() {
        visionComparisonResult = nil
    }

    func reportVisionComparisonPhotoLoadFailure() {
        visionComparisonError = "照片读取失败，请换一张重试"
    }

    nonisolated private static func prettyJSON(_ receipt: ParsedReceipt) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(receipt), as: UTF8.self)
    }

    func updateDefaultCurrency(_ currency: Currency) {
        defaultCurrency = currency
        settingsStore.saveDefaultCurrency(currency)
    }

    func updateDefaultPayer(_ personId: UUID?) {
        defaultPayerId = personId
        settingsStore.saveDefaultPayerId(personId)
    }
}

private enum ReceiptVisionComparisonError: Error {
    case invalidImage
    case imageCompressionFailed
}
