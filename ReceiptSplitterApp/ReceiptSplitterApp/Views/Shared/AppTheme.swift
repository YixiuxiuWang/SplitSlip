import ReceiptSplitterCore
import SwiftUI

enum AppTheme {
    static let inkHex = "#17221F"
    static let mutedHex = "#66736E"
    static let quietHex = "#98A7A2"
    static let backgroundHex = "#F8FBFA"
    static let surfaceHex = "#FFFFFF"
    static let surfaceTintHex = "#F4F8F6"
    static let lineHex = "#D6E4DF"
    static let lineSoftHex = "#E4EEE9"
    static let chipTintHex = "#DEF2F1"

    static let primaryHex = "#5B7F75"
    static let selfHex = "#4AC7A1"
    static let alexHex = "#5C96B1"
    static let miaHex = "#D88090"
    static let benHex = "#947D99"
    static let warmHex = "#D89161"
    static let negativeHex = "#DD4E70"

    static let personColorPalette = [
        selfHex,
        alexHex,
        miaHex,
        benHex,
        warmHex,
        negativeHex
    ]

    static let ink = Color(hex: inkHex)
    static let muted = Color(hex: mutedHex)
    static let quiet = Color(hex: quietHex)
    static let background = Color(hex: backgroundHex)
    static let surface = Color(hex: surfaceHex)
    static let surfaceTint = Color(hex: surfaceTintHex)
    static let line = Color(hex: lineHex)
    static let lineSoft = Color(hex: lineSoftHex)
    static let chipTint = Color(hex: chipTintHex)
    static let primary = Color(hex: primaryHex)
    static let negative = Color(hex: negativeHex)

    static func amountColor(minorUnits: Int) -> Color {
        minorUnits < 0 ? negative : primary
    }
}

struct CurrencySegmentedControl: View {
    @Binding var selection: Currency

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Currency.allCases, id: \.self) { currency in
                Button {
                    selection = currency
                } label: {
                    Text(currency.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(selection == currency ? .white : AppTheme.muted)
                        .frame(width: 54, height: 30)
                        .background {
                            if selection == currency {
                                Capsule().fill(AppTheme.primary)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityValue(selection == currency ? "已选择" : "")
            }
        }
        .padding(3)
        .background(AppTheme.chipTint)
        .clipShape(Capsule())
        .overlay {
            Capsule().stroke(AppTheme.line, lineWidth: 1)
        }
    }
}

struct AppCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(AppTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(AppTheme.line, lineWidth: 1)
            }
            .shadow(color: AppTheme.ink.opacity(0.05), radius: 22, x: 0, y: 12)
    }
}

struct AppScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(AppTheme.background.ignoresSafeArea())
            .foregroundStyle(AppTheme.ink)
    }
}

extension View {
    func appCard(cornerRadius: CGFloat = 24, padding: CGFloat = 18) -> some View {
        modifier(AppCardModifier(cornerRadius: cornerRadius, padding: padding))
    }

    func appScreenBackground() -> some View {
        modifier(AppScreenBackground())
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
