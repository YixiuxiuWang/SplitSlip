import SwiftUI
import ReceiptSplitterCore

struct PersonBalanceCard: View {
    let person: Person
    let usdMinor: Int
    let rmbMinor: Int
    let selectedCurrency: Currency

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(Color(hex: person.themeColorHex))
                .frame(width: 52, height: 52)
                .overlay {
                    Text(String(person.name.prefix(1)))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                Text(balanceDescription)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            Spacer()
            Text(displayAmount)
                .font(.title3.weight(.bold))
                .foregroundStyle(AppTheme.amountColor(minorUnits: selectedAmount))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .appCard(cornerRadius: 24, padding: 16)
    }

    private var selectedAmount: Int {
        switch selectedCurrency {
        case .usd:
            usdMinor
        case .rmb:
            rmbMinor
        }
    }

    private var displayAmount: String {
        AmountFormatter.signed(selectedAmount, currency: selectedCurrency)
    }

    private var balanceDescription: String {
        switch selectedAmount {
        case let amount where amount > 0:
            return "欠我 \(Money(minorUnits: amount, currency: selectedCurrency).displayString)"
        case let amount where amount < 0:
            return "我欠 TA \(Money(minorUnits: abs(amount), currency: selectedCurrency).displayString)"
        default:
            return "已结清"
        }
    }
}
