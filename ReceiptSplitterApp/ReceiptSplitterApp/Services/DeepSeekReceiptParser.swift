import Foundation
import ReceiptSplitterCore

final class DeepSeekReceiptParser {
    private let apiKey: String
    private let session: URLSession
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!

    init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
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
        Treat coupon, coupons, discount, discounts, promotion, promo, reward, rewards, savings, member savings, offer, 优惠券, 优惠, 折扣, 满减, 立减, 会员折扣, and 省 as receipt-level discounts unless the OCR text clearly attaches the discount to a single item.
        Return receipt-level discounts as a positive integer in discountMinor. Do not add coupon or discount lines to items.
        If tax or tip/service charge appears, put those values in taxMinor and tipMinor.
        The returned numbers must satisfy items + tax + tip - discount = total. If an OCR line looks monetary but cannot be assigned, keep it in unassignedAmountLines.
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

    func parse(layout: OCRLayout, currency: Currency, peopleNames: [String]) async throws -> ParsedReceipt {
        let request = try makeRequest(layout: layout, currency: currency, peopleNames: peopleNames)
        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            throw DeepSeekReceiptParserError.invalidStatusCode(httpResponse.statusCode)
        }

        let completion = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        guard let content = completion.choices.first?.message.content else {
            throw DeepSeekReceiptParserError.missingContent
        }
        return try JSONDecoder().decode(ParsedReceipt.self, from: Data(content.utf8))
    }
}

enum DeepSeekReceiptParserError: Error, Equatable {
    case invalidStatusCode(Int)
    case missingContent
}

private struct ChatCompletionResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String
    }
}
