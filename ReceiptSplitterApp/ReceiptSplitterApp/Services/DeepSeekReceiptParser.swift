import Foundation
import ReceiptSplitterCore

final class DeepSeekReceiptParser {
    private let apiKey: String
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func makeRequest(layout: OCRLayout, currency: Currency, peopleNames: [String]) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let layoutText = layout.lines
            .map { "\($0.text) | x:\($0.x) y:\($0.y) w:\($0.width) h:\($0.height)" }
            .joined(separator: "\n")
        let prompt = """
        Parse this receipt OCR layout into strict JSON matching the ParsedReceipt contract. Currency: \(currency.rawValue). Known people: \(peopleNames.joined(separator: ", ")).
        Return exactly one JSON object with this shape:
        {
          "merchantName": String,
          "dateISO8601": String,
          "currency": "USD" | "RMB",
          "items": [{ "name": String, "quantity": Number, "amountMinor": Int, "sourceLine": String }],
          "taxMinor": Int,
          "tipMinor": Int,
          "discountMinor": Int,
          "totalMinor": Int,
          "unassignedAmountLines": [String]
        }
        All *Minor fields are integer minor units, such as cents or fen, with no decimals. Do not calculate split balances.
        OCR layout:
        \(layoutText)
        """
        let body: [String: Any] = [
            "model": "deepseek-chat",
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": "You convert receipt OCR text layout into exact structured receipt JSON. Do not calculate split balances."],
                ["role": "user", "content": prompt]
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
