import SwiftUI
import ReceiptSplitterCore

struct PersonBalanceCard: View {
    let person: Person
    let usdMinor: Int
    let rmbMinor: Int
    let selectedCurrency: Currency
    /// 自带卡片外壳。多行合并进同一张卡时传 `false`——
    /// 否则就是卡里套卡，圆角和阴影叠两层。
    var showsCard = true

    var body: some View {
        HStack(spacing: Space.lg) {
            PersonAvatar(name: person.name, colorHex: person.themeColorHex, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                    // 单行省略，不折行：名字折成两行时金额会对不齐整摞卡片的行高，
                    // 跟分账 chip、人头栏的截断方式也一致。全名留给读屏。
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(balanceDescription)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(displayAmount)
                .font(.title3.weight(.bold))
                .foregroundStyle(AppTheme.amountColor(minorUnits: selectedAmount))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.horizontal, showsCard ? 0 : Space.xl)
        .padding(.vertical, showsCard ? 0 : Space.lg)
        .modifier(OptionalCard(enabled: showsCard))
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
