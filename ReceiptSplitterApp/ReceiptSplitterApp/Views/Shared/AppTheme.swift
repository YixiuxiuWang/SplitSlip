import ReceiptSplitterCore
import SwiftUI
import UIKit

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

    static let ink = Color(lightHex: inkHex, darkHex: "#E7F0EC")
    static let muted = Color(lightHex: mutedHex, darkHex: "#9AAAA4")
    static let quiet = Color(lightHex: quietHex, darkHex: "#69786F")
    static let background = Color(lightHex: backgroundHex, darkHex: "#101614")
    static let surface = Color(lightHex: surfaceHex, darkHex: "#1B2320")
    static let surfaceTint = Color(lightHex: surfaceTintHex, darkHex: "#232D29")
    static let line = Color(lightHex: lineHex, darkHex: "#33413B")
    static let lineSoft = Color(lightHex: lineSoftHex, darkHex: "#2B3631")
    static let chipTint = Color(lightHex: chipTintHex, darkHex: "#1F332E")
    static let primary = Color(lightHex: primaryHex, darkHex: "#83AC9F")
    static let negative = Color(lightHex: negativeHex, darkHex: "#E97089")

    /// Card shadow fades out in dark mode where the stroke carries the depth cue.
    static let cardShadow = Color(lightHex: inkHex, darkHex: "#000000", lightAlpha: 0.05, darkAlpha: 0.0)

    static func amountColor(minorUnits: Int) -> Color {
        minorUnits < 0 ? negative : primary
    }
}

/// Signed money presentation shared across balance and activity rows so the
/// "+/-" convention stays identical everywhere: "+12.00" / "-12.00" / "0.00".
enum AmountFormatter {
    static func signed(_ minorUnits: Int, currency: Currency) -> String {
        let magnitude = Money(minorUnits: abs(minorUnits), currency: currency).displayString
        if minorUnits > 0 { return "+\(magnitude)" }
        if minorUnits < 0 { return "-\(magnitude)" }
        return magnitude
    }
}

struct CurrencySegmentedControl: View {
    @Binding var selection: Currency
    @ScaledMetric(relativeTo: .caption) private var segmentWidth: CGFloat = 54
    @ScaledMetric(relativeTo: .caption) private var segmentHeight: CGFloat = 30

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Currency.allCases, id: \.self) { currency in
                Button {
                    selection = currency
                } label: {
                    Text(currency.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(selection == currency ? .white : AppTheme.muted)
                        .frame(width: segmentWidth, height: segmentHeight)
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
            .shadow(color: AppTheme.cardShadow, radius: 22, x: 0, y: 12)
    }
}

struct AppScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(AppBackground())
            .foregroundStyle(AppTheme.ink)
    }
}

/// Soft, low-opacity theme-color wave bands framing the top and bottom of every
/// screen, each offset in phase so they weave together. Smaller bands top and
/// bottom keep the middle calm. Purely decorative depth under the content cards.
struct AppBackground: View {
    private struct Wave {
        let color: Color
        let baseline: CGFloat
        let amplitude: CGFloat
        let phase: CGFloat
        let opacity: Double
    }

    // Drawn back-to-front: earlier entries sit behind later ones.
    private let topWaves: [Wave] = [
        Wave(color: Color(hex: AppTheme.benHex), baseline: 0.20, amplitude: 0.034, phase: 0.80, opacity: 0.13),
        Wave(color: Color(hex: AppTheme.alexHex), baseline: 0.155, amplitude: 0.038, phase: 0.20, opacity: 0.14),
        Wave(color: Color(hex: AppTheme.selfHex), baseline: 0.11, amplitude: 0.040, phase: 0.60, opacity: 0.15)
    ]
    private let bottomWaves: [Wave] = [
        Wave(color: Color(hex: AppTheme.warmHex), baseline: 0.17, amplitude: 0.034, phase: 0.30, opacity: 0.12),
        Wave(color: Color(hex: AppTheme.miaHex), baseline: 0.12, amplitude: 0.038, phase: 0.70, opacity: 0.13)
    ]

    var body: some View {
        ZStack {
            AppTheme.background
            ForEach(0..<topWaves.count, id: \.self) { index in
                let wave = topWaves[index]
                WaveBand(edge: .top, baselineRatio: wave.baseline, amplitudeRatio: wave.amplitude, phase: wave.phase)
                    .fill(wave.color.opacity(wave.opacity))
            }
            ForEach(0..<bottomWaves.count, id: \.self) { index in
                let wave = bottomWaves[index]
                WaveBand(edge: .bottom, baselineRatio: wave.baseline, amplitudeRatio: wave.amplitude, phase: wave.phase)
                    .fill(wave.color.opacity(wave.opacity))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// A band filling from one edge (top or bottom) to a single gentle sine curve.
private struct WaveBand: Shape {
    enum Edge { case top, bottom }

    var edge: Edge
    var baselineRatio: CGFloat
    var amplitudeRatio: CGFloat
    var phase: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let amplitude = rect.height * amplitudeRatio
        let steps = 48
        let baseline = edge == .top ? rect.height * baselineRatio : rect.height * (1 - baselineRatio)
        let edgeY: CGFloat = edge == .top ? 0 : rect.height
        path.move(to: CGPoint(x: 0, y: edgeY))
        path.addLine(to: CGPoint(x: 0, y: baseline))
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let x = rect.width * t
            let y = baseline + sin((t + phase) * 2 * .pi) * amplitude
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.width, y: edgeY))
        path.closeSubpath()
        return path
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
        let components = Self.rgbComponents(fromHex: hex)
        self.init(red: components.red, green: components.green, blue: components.blue)
    }

    /// Resolves to a different color per interface style so the theme adapts to dark mode.
    init(lightHex: String, darkHex: String, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traitCollection in
            let hex = traitCollection.userInterfaceStyle == .dark ? darkHex : lightHex
            let alpha = traitCollection.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
            let components = Self.rgbComponents(fromHex: hex)
            return UIColor(red: components.red, green: components.green, blue: components.blue, alpha: alpha)
        })
    }

    private static func rgbComponents(fromHex hex: String) -> (red: Double, green: Double, blue: Double) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var int: UInt64 = 0
        Scanner(string: value).scanHexInt64(&int)
        return (
            red: Double((int >> 16) & 0xff) / 255,
            green: Double((int >> 8) & 0xff) / 255,
            blue: Double(int & 0xff) / 255
        )
    }
}
