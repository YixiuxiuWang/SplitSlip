import SwiftUI
import ReceiptSplitterCore

/// 商品档案的填写入口。
///
/// 实测 90% 的商品行既没有称重副行也没有包装规格，克数只能在这里填一次然后永久复用。
/// 所以这个界面的重点不是「管理档案」，而是**告诉你接下来该填哪个**——
/// 缺口按累计花费排序，买菜重复度极高，填掉花钱最多的几十个就覆盖了大部分支出，
/// 长尾根本不用管。
struct PantryProfileView: View {
    @Environment(\.dismiss) private var dismiss
    let ledgerViewModel: LedgerViewModel

    @State private var editingTarget: EditTarget?

    /// 点开填写表单时带过去的上下文。既可能是「还没填的缺口」，
    /// 也可能是「回头改已经填过的」。
    struct EditTarget: Identifiable {
        let id: String
        let strictKey: String
        let looseKey: String
        let displayName: String
        let packSize: PackSize?
        /// 这个商品到底缺什么，由 `PantryProfileResolver.gaps` 判定。
        /// **表单必须照它来问**：称重商品（每次买的分量都不一样）不缺「每件多少克」，
        /// 界面自己按有没有 packSize 猜，就会把那个有害的字段问出来。
        let missing: Set<PantryProfileGap.Missing>
        let existing: PantryProfile?
    }

    private var gaps: [PantryProfileGap] { ledgerViewModel.pantryProfileGaps }
    private var filled: [PantryProfile] {
        ledgerViewModel.pantryProfiles.sorted { $0.displayName < $1.displayName }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    intro
                    if !gaps.isEmpty { gapSection }
                    if !filled.isEmpty { filledSection }
                    if gaps.isEmpty && filled.isEmpty { emptyState }
                }
                .padding(24)
            }
            .appScreenBackground()
            .navigationTitle("商品档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(item: $editingTarget) { target in
                PantryProfileEditSheet(target: target) { profile in
                    ledgerViewModel.upsertPantryProfile(profile)
                } onDelete: {
                    ledgerViewModel.deletePantryProfile(strictKey: target.strictKey)
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("小票上大多只有价格，没有重量和营养。这里填一次，以后每次买同一样东西都自动算。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
            Text("按花钱多少排序，从上往下填就行——填掉前几十个基本就够用了。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
        }
    }

    private var gapSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "questionmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                Text("还差档案")
                    .font(.title3.weight(.bold))
                Spacer()
                Text("\(gaps.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
            }

            VStack(spacing: 0) {
                ForEach(Array(gaps.prefix(50).enumerated()), id: \.element.strictKey) { index, gap in
                    Button {
                        editingTarget = EditTarget(
                            id: gap.strictKey,
                            strictKey: gap.strictKey,
                            looseKey: gap.looseKey,
                            displayName: gap.displayName,
                            packSize: gap.packSize,
                            missing: gap.missing,
                            existing: ledgerViewModel.pantryProfiles.first { $0.strictKey == gap.strictKey }
                        )
                    } label: {
                        gapRow(gap)
                    }
                    .buttonStyle(.plain)

                    if index < min(gaps.count, 50) - 1 { Divider() }
                }
            }
            .background(AppTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
        }
    }

    private func gapRow(_ gap: PantryProfileGap) -> some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(gap.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("买过 \(gap.purchaseCount) 次")
                    Text("·")
                    Text(Money(minorUnits: gap.totalSpendMinor, currency: .usd).displayString)
                }
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
            }
            Spacer()
            HStack(spacing: 6) {
                if gap.missing.contains(.grams) { missingChip("缺重量") }
                if gap.missing.contains(.nutrition) { missingChip("缺营养") }
            }
            Image(systemName: "chevron.right")
                .font(.fieldLabel)
                .foregroundStyle(AppTheme.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Space.md)
        .contentShape(Rectangle())
    }

    private func missingChip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(AppTheme.chipTint)
            .foregroundStyle(AppTheme.primary)
            .clipShape(Capsule())
    }

    private var filledSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                Text("已填")
                    .font(.title3.weight(.bold))
                Spacer()
                Text("\(filled.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
            }

            VStack(spacing: 0) {
                ForEach(Array(filled.enumerated()), id: \.element.id) { index, profile in
                    Button {
                        editingTarget = EditTarget(
                            id: profile.strictKey,
                            strictKey: profile.strictKey,
                            looseKey: profile.looseKey,
                            displayName: profile.displayName,
                            packSize: nil,
                            // 已填条目回头改：两个字段都放开，改什么都行。
                            missing: Set(PantryProfileGap.Missing.allCases),
                            existing: profile
                        )
                    } label: {
                        HStack(spacing: Space.md) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(profile.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(summary(for: profile))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.fieldLabel)
                                .foregroundStyle(AppTheme.muted)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, Space.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < filled.count - 1 { Divider() }
                }
            }
            .background(AppTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
        }
    }

    private func summary(for profile: PantryProfile) -> String {
        var parts: [String] = []
        if let grams = profile.unitGrams {
            parts.append("每件 \(NSDecimalNumber(decimal: grams).doubleValue.formatted(.number.precision(.fractionLength(0)))) g")
        }
        if let density = profile.gramsPerMilliliter {
            parts.append("密度 \(NSDecimalNumber(decimal: density).doubleValue.formatted(.number.precision(.fractionLength(2))))")
        }
        if let nutrition = profile.nutrition {
            parts.append("蛋白 \(NSDecimalNumber(decimal: nutrition.proteinGramsPer100g).doubleValue.formatted(.number.precision(.fractionLength(1))))g/100g")
        }
        return parts.isEmpty ? "还没填内容" : parts.joined(separator: " · ")
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "scalemass",
            title: "还没有扫过小票，先记几笔再回来填档案。",
            tint: AppTheme.paletteColor(AppTheme.selfHex)
        )
    }
}

/// 填写表单。**只问票面给不出的那部分**——有包装规格就不问单位重量，
/// 是体积规格才问密度。每多问一个字段就多一分不想填的理由。
/// 注：**不设为 private**，好让 UI 快照工具能单独渲它。
/// 这个表单曾经把输入框挤成零宽（标题一长 + `maxWidth` 不是下限），
/// 界面上根本点不中，而当时快照只渲了列表没渲表单，所以一路漏到真机才发现。
struct PantryProfileEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let target: PantryProfileView.EditTarget
    let onSave: (PantryProfile) -> Void
    let onDelete: () -> Void

    @State private var unitGramsText: String
    @State private var densityText: String
    @State private var proteinText: String
    @State private var kcalText: String

    init(target: PantryProfileView.EditTarget,
         onSave: @escaping (PantryProfile) -> Void,
         onDelete: @escaping () -> Void) {
        self.target = target
        self.onSave = onSave
        self.onDelete = onDelete
        let existing = target.existing
        _unitGramsText = State(initialValue: existing?.unitGrams.map { Self.text($0) } ?? "")
        _densityText = State(initialValue: existing?.gramsPerMilliliter.map { Self.text($0) } ?? "")
        _proteinText = State(initialValue: existing?.nutrition.map { Self.text($0.proteinGramsPer100g) } ?? "")
        _kcalText = State(initialValue: existing?.nutrition?.kcalPer100g.map { Self.text($0) } ?? "")
    }

    private static func text(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    /// 该不该问「每件多少克」。以 Core 判定的缺口为准：
    /// 票面印了质量规格算得出来、称重商品问了有害，两种情况 `missing` 里都没有 `.grams`。
    private var needsUnitGrams: Bool {
        target.missing.contains(.grams) && target.packSize?.grams == nil
    }
    /// 只有体积规格才需要密度——加仑换克得知道这东西多稠。
    private var needsDensity: Bool {
        target.missing.contains(.grams) && target.packSize?.milliliters != nil
    }

    private var canSave: Bool {
        [unitGramsText, densityText, proteinText, kcalText].contains { decimal($0) != nil }
    }

    private func decimal(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let value = Decimal(string: trimmed), value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(target.displayName)
                        .font(.subheadline.weight(.semibold))
                    if let packSize = target.packSize {
                        LabeledContent("票面规格",
                                       value: "\(NSDecimalNumber(decimal: packSize.value).doubleValue.formatted()) \(packSize.unit.rawValue.uppercased())")
                    }
                } footer: {
                    Text("这些数填一次就够，以后每次买同一样东西都自动套用。")
                }

                if needsDensity {
                    Section {
                        numberField("密度", unit: "g / mL", text: $densityText)
                    } footer: {
                        Text("票面只印了体积，换算成克需要密度。牛奶约 1.03，食用油约 0.92，酱油约 1.2。")
                    }
                } else if needsUnitGrams {
                    Section {
                        numberField("每件净含量", unit: "g", text: $unitGramsText)
                    } footer: {
                        Text("小票没印重量和规格，只能看包装填。整包的净含量就行。")
                    }
                }

                Section {
                    numberField("蛋白质", unit: "g / 100g", text: $proteinText)
                    numberField("热量", unit: "kcal / 100g", text: $kcalText)
                } header: {
                    Text("营养")
                } footer: {
                    Text("照着包装上的营养成分表填。热量选填——做饭放的油和酱料里的糖都不在小票上，热量会系统性偏低，蛋白质没有这个问题。")
                }

                if target.existing != nil {
                    Section {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Text("删除这条档案").frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle("填写档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(!canSave)
                }
            }
        }
    }

    /// 一行「标题 —— 输入框 单位」。
    ///
    /// 原来写成 `Text + Spacer + TextField(maxWidth: 110)`，`maxWidth` 只是上限不是下限：
    /// 标题一长就把输入框挤到接近零宽，真机上既看不见也点不中，输的字全部落空。
    /// 现在给输入框 `minWidth` 和更高的 `layoutPriority`，让标题去换行，
    /// 再补一个占位符，至少有个看得见、点得到的目标。
    private func numberField(_ title: String, unit: String, text: Binding<String>) -> some View {
        HStack(spacing: Space.sm) {
            Text(title)
                .layoutPriority(0)
            Spacer(minLength: 8)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 72, idealWidth: 96, maxWidth: 120)
                .layoutPriority(1)
            Text(unit)
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
                .layoutPriority(1)
        }
    }

    private func save() {
        let protein = decimal(proteinText)
        let nutrition = protein.map {
            PantryNutrition(proteinGramsPer100g: $0, kcalPer100g: decimal(kcalText))
        }
        onSave(PantryProfile(
            id: target.existing?.id ?? UUID(),
            strictKey: target.strictKey,
            looseKey: target.looseKey,
            displayName: target.displayName,
            unitGrams: decimal(unitGramsText),
            gramsPerMilliliter: decimal(densityText),
            nutrition: nutrition
        ))
        dismiss()
    }
}
