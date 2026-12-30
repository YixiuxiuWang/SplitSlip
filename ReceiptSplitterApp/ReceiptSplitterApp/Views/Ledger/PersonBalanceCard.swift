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
        AdaptiveHStack(spacing: Space.md, alignment: .center) {
            HStack(spacing: Space.md) {
                PersonAvatar(name: person.name, colorHex: person.themeColorHex, size: 44)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(person.name)
                        .font(.headline)
                        .foregroundStyle(AppTheme.ink)
                        .lineLimit(2)
                    Label(balanceDescription, systemImage: direction)
                        .font(.supporting)
                        .foregroundStyle(AppTheme.amountColor(minorUnits: selectedAmount))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(displayAmount)
                .font(.title3.bold())
                .foregroundStyle(AppTheme.amountColor(minorUnits: selectedAmount))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .padding(.vertical, showsCard ? 0 : Space.md)
        .accessibilityElement(children: .combine)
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

    private var direction: String {
        if selectedAmount == 0 { return "checkmark" }
        return selectedAmount > 0 ? "arrow.down.left" : "arrow.up.right"
    }

    private var balanceDescription: String {
        if selectedAmount == 0 { return "已结清" }
        return selectedAmount > 0 ? "对方欠我" : "我欠对方"
    }
}
