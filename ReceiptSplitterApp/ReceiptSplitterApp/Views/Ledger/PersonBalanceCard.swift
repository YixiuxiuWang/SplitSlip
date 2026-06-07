import SwiftUI
import ReceiptSplitterCore

struct PersonBalanceCard: View {
    let person: Person
    let usdMinor: Int
    let rmbMinor: Int

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: person.themeColorHex))
                .frame(width: 44, height: 44)
                .overlay(Text(String(person.name.prefix(1))).foregroundStyle(.white).fontWeight(.bold))
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name).font(.headline)
                Text("USD \(Money(minorUnits: usdMinor, currency: .usd).displayString) · RMB \(Money(minorUnits: rmbMinor, currency: .rmb).displayString)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }
}

extension Color {
    init(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var int: UInt64 = 0
        Scanner(string: value).scanHexInt64(&int)
        self.init(
            red: Double((int >> 16) & 0xff) / 255,
            green: Double((int >> 8) & 0xff) / 255,
            blue: Double(int & 0xff) / 255
        )
    }
}
