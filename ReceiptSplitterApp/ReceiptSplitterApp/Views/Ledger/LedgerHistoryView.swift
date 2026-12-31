import SwiftUI
import ReceiptSplitterCore

struct HistoryLink: View {
    enum Placement { case settings, clock, receipt(UUID) }
    let ledger: LedgerViewModel
    let placement: Placement

    private var receiptID: UUID? {
        if case let .receipt(id) = placement { return id }
        return nil
    }

    var body: some View {
        NavigationLink {
            LedgerHistoryView(ledger: ledger, receiptID: receiptID)
        } label: {
            switch placement {
            case .clock:
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .foregroundStyle(AppTheme.onHero)
                    .background(AppTheme.onHero.opacity(0.13), in: Circle())
                    .accessibilityLabel("版本记录")
            case .settings:
                LedgerDataRow("版本记录", "查看每一步改动，按需回退", "clock.arrow.circlepath")
            case .receipt:
                LedgerDataRow("这笔的经过", nil, "clock.arrow.circlepath")
            }
        }
        .buttonStyle(.plain)
    }
}

extension LedgerHistory {
    struct Day: Identifiable {
        let id: Date
        var rows: [HistoryStep]
    }

    func timeline(receiptID: UUID? = nil, query: String = "", pantry: Bool = false, limit: Int = .max) -> [Day] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var days: [Day] = []
        var matched = 0
        let calendar = Calendar.current
        for step in steps.reversed() {
            if let receiptID, !step.receipts.contains(receiptID) { continue }
            if step.pantryOnly && !pantry && needle.isEmpty { continue }
            if !needle.isEmpty && !step.title.localizedCaseInsensitiveContains(needle)
                && !step.search.localizedCaseInsensitiveContains(needle) { continue }
            let day = calendar.startOfDay(for: step.date)
            if days.last?.id != day { days.append(Day(id: day, rows: [])) }
            days[days.count - 1].rows.append(step)
            matched += 1
            if matched >= limit { break }
        }
        return days
    }
}

private struct HistoryTitle: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let i = text.firstIndex(where: { $0 == "$" || $0 == "¥" }) {
            let amounts = String(text[i...]).replacingOccurrences(of: " → ", with: "\n→ ")
                .replacingOccurrences(of: "等 ", with: "\n等 ")
            let prefix = i == text.startIndex ? "" : String(text[..<i]) + "\n"
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize { Text(text).fixedSize() }
                Text(prefix + amounts).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityLabel(text)
        } else {
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension HistoryStep {
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current, weekday: Bool = false) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "今天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "昨天" }
        let year = calendar.component(.year, from: date)
        let prefix = year == calendar.component(.year, from: now) ? "" : "\(year)年"
        let day = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: date) - 1]
        return prefix + "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日" + (weekday ? " 周" + day : "")
    }

    var clock: String { AppDateFormat.clock(date) }

    // 读取写入时的说明，避免把后来的店名或金额带进旧记录，也不用逐行重建账本。
    var lines: (heading: String, action: String?) {
        if origin == .rollback { return (title, nil) }
        if receipts.count == 1 {
            for verb in ["记了 ", "删了 "] where title.hasPrefix(verb) {
                if let boundary = title.lastIndex(of: " "), boundary > title.index(title.startIndex, offsetBy: verb.count) {
                    return (String(title[..<boundary].dropFirst(verb.count)), verb + title[title.index(after: boundary)...])
                }
            }
            if let split = title.lastIndex(of: "：") {
                return (String(title[..<split]), String(title[title.index(after: split)...]))
            }
        }
        return (title, nil)
    }

    var symbol: String {
        switch origin {
        case .start: "flag"
        case .phone: "iphone"
        case .fish: "bubble.left.and.bubble.right"
        case .recurring: "calendar"
        case .migration: "shippingbox"
        case .rollback: "arrow.uturn.backward"
        case .missed, .restart: "pencil"
        }
    }
}

private struct TimelineEntry: View {
    let step: HistoryStep
    let current: Bool
    let first: Bool
    let last: Bool
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let lines = step.lines
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.md))
        layout {
            HStack(spacing: Space.sm) {
                Text(step.clock).font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(AppTheme.muted).fixedSize()
                if size.isAccessibilitySize { marker }
            }
            .padding(.top, Space.lg)
            if !size.isAccessibilitySize {
                Color.clear.frame(width: 20)
                    .overlay {
                        VStack(spacing: 0) {
                            Rectangle().fill(first ? Color.clear : AppTheme.line)
                                .frame(width: 1, height: Space.lg + Space.sm)
                            marker
                            Rectangle().fill(last ? Color.clear : AppTheme.line).frame(width: 1)
                        }
                        // 向上接到上一行末端，标记本身占据的区间不画线。
                        .padding(.top, -Space.sm)
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                if current {
                    Text("现在").font(.caption.bold()).foregroundStyle(AppTheme.primary)
                }
                Text(lines.heading).font(.headline)
                if let action = lines.action {
                    HistoryTitle(text: action).font(.subheadline.monospacedDigit())
                }
                Label(step.origin.label, systemImage: step.symbol)
                    .font(.caption).foregroundStyle(AppTheme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, size.isAccessibilitySize ? 0 : Space.lg)
            .padding(.bottom, Space.lg)
            .overlay(alignment: .bottom) { if !last { AppTheme.lineSoft.frame(height: 1) } }
            if !size.isAccessibilitySize {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(AppTheme.muted)
                    .padding(.top, Space.xl).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var marker: some View {
        Group {
            if current {
                Image(systemName: "fish.fill").font(.system(size: 18)).foregroundStyle(AppTheme.primary)
            } else {
                Circle().stroke(AppTheme.muted, lineWidth: 2).frame(width: 8, height: 8)
            }
        }
        .frame(width: 20, height: 20).accessibilityHidden(true)
    }
}

struct LedgerHistoryView: View {
    let ledger: LedgerViewModel
    var receiptID: UUID?
    @State private var query = ""
    @State private var pantry = false
    @State private var limit = 80

    var body: some View {
        let history = ledger.history
        let days = history.timeline(receiptID: receiptID, query: query, pantry: pantry, limit: limit)
        let total = receiptID.map { id in history.steps.filter { $0.receipts.contains(id) }.count } ?? history.steps.count
        let latest = history.steps.last { entry in receiptID.map(entry.receipts.contains) ?? true }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HeroPanel(spacing: Space.xs, floatingCard: true) {
                    Text("一共 \(total) 步").font(.title.bold()).foregroundStyle(AppTheme.onHero)
                    if let latest {
                        Text("最近一次 \(HistoryStep.day(latest.date, weekday: true)) \(latest.clock)")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(AppTheme.onHeroMuted)
                    }
                    Color.clear.frame(height: Space.md)
                }
                .padding(.horizontal, -Space.lg)
                HStack(spacing: Space.sm) {
                    Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.muted)
                    TextField("搜人名或商家", text: $query).submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("清除搜索").frame(minWidth: 44, minHeight: 44)
                    }
                }
                .padding(.horizontal, Space.md).frame(minHeight: 46)
                .moduleCard(vertical: Space.sm)
                if let warning = history.warning {
                    Label(warning, systemImage: "exclamationmark.circle").font(.subheadline).padding(.top, Space.md)
                }
                if days.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "还没有记录" : "没找到相关记录",
                        systemImage: "clock.arrow.circlepath",
                        description: Text(query.isEmpty ? "下次改动会出现在这里。" : "试试其他人名或商家。"))
                    .moduleCard(light: true)
                    .padding(.top, Space.lg)
                }
                ForEach(days) { day in
                    VStack(alignment: .leading, spacing: Space.sm) {
                        CardHeader(icon: "calendar", title: HistoryStep.day(day.id, weekday: true), tint: AppTheme.primary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(day.rows) { step in
                            NavigationLink { HistoryDetailView(ledger: ledger, step: step) } label: {
                                TimelineEntry(step: step, current: step.id == latest?.id,
                                              first: step.id == day.rows.first?.id, last: step.id == day.rows.last?.id)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .moduleCard(light: day.id != days.first?.id)
                    .padding(.top, Space.lg)
                }
                if days.reduce(0, { $0 + $1.rows.count }) == limit {
                    ProgressView().frame(maxWidth: .infinity)
                        .id(limit).onAppear { limit += 80 }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.bottom, Space.xl)
        }
        .onChange(of: query) { limit = 80 }
        .onChange(of: pantry) { limit = 80 }
        .scrollDismissesKeyboard(.interactively)
        .glassTabBarClearance()
        .oceanScreen()
        .navigationTitle(receiptID == nil ? "版本记录" : "这笔的经过")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if receiptID == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("也看冰箱和商品档案", isOn: $pantry)
                    } label: {
                        Image(systemName: pantry ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .foregroundStyle(AppTheme.onHero)
                            .accessibilityLabel("筛选记录")
                    }
                }
            }
        }
    }
}

struct HistoryDetailView: View {
    let ledger: LedgerViewModel
    let step: HistoryStep
    @Environment(\.dismiss) private var dismiss
    @State private var plan: HistoryPlan?
    @State private var problem: String?

    var body: some View {
        let comparison = try? ledger.history.comparison(step)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.lg) {
                Text("\(AppDateFormat.timestamp(step.date)) · \(step.origin.label)").font(.subheadline).foregroundStyle(AppTheme.muted)
                HistoryTitle(text: step.title).font(.title2.bold())
                if let change = comparison {
                    if ledger.history.steps.first == step {
                        Text("当时有 \(change.after.receipts.count) 笔账，\(change.after.people.count) 位其他成员。")
                    } else {
                        if step.origin == .migration {
                            let added = Set(change.after.receipts.map(\.id)).subtracting(change.before.receipts.map(\.id))
                            Text("撤掉这一步会拿走当时新增的 \(added.count) 笔账。").foregroundStyle(AppTheme.negative)
                        }
                    HistoryChanges(change: change)
                    }
                    if ledger.readOnlyReason != nil {
                        Label("现在只能查看，不能回退。", systemImage: "lock")
                    } else {
                        Text("回退也会留下一步记录，之后还能撤掉。").font(.footnote).foregroundStyle(AppTheme.muted)
                    }
                } else {
                    Text(HistoryProblem.damaged.rawValue)
                }
            }
            .moduleCard()
            .padding(Space.lg)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if comparison != nil && ledger.readOnlyReason == nil {
                VStack(spacing: Space.sm) {
                    if step != ledger.history.steps.first {
                        Button { prepare(false) } label: {
                            Label("撤掉这一步", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(AppTheme.primary).foregroundStyle(AppTheme.onAccent).controlSize(.large)
                    }
                    Button { prepare(true) } label: {
                        Label("整本回到这一刻", systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }.actionSurface()
            }
        }
        .glassTabBarClearance()
        .background(AppTheme.background)
        .foregroundStyle(AppTheme.ink)
        .tint(AppTheme.primary)
        .navigationTitle("这一步的改动")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $plan) { preview in
            NavigationStack {
                HistoryConfirmView(ledger: ledger, plan: preview) {
                    plan = nil
                    dismiss()
                }
            }
        }
        .alert("暂时不能回退", isPresented: .constant(problem != nil)) {
            Button("好") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    private func prepare(_ whole: Bool) {
        do { plan = try ledger.historyPlan(step, wholeBook: whole) }
        catch { problem = error.localizedDescription }
    }
}

struct HistoryConfirmView: View {
    let ledger: LedgerViewModel
    let plan: HistoryPlan
    let completed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.lg) {
                Text(plan.wholeBook ? "回到 \(AppDateFormat.timestamp(plan.step.date))" : "撤掉这一步").font(.title2.bold())
                if !plan.wholeBook { HistoryTitle(text: plan.step.title).font(.headline) }
                if plan.conflict {
                    Label("这一步里的内容后来又改过。继续会覆盖后来的修改，请核对下面的变化。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(AppTheme.negative)
                }
                Text(plan.wholeBook ? "整本会变回这一步刚做完时的样子。" : "只撤掉这一步，其他账会保留。")
                if plan.step.origin == .migration && !plan.wholeBook {
                    let removed = Set(plan.changes.before.receipts.map(\.id)).subtracting(plan.changes.after.receipts.map(\.id))
                    Text("确认后会拿走 \(removed.count) 笔账。").bold().foregroundStyle(AppTheme.negative)
                }
                HistoryChanges(change: plan.changes)
                Text("会新增一条回退记录，之后还能撤掉。").font(.footnote).foregroundStyle(AppTheme.muted)
            }
            .moduleCard()
            .padding(Space.lg)
        }
        .actionBar {
            Button {
                do {
                    try ledger.restoreHistory(plan)
                    completed()
                } catch { problem = error.localizedDescription }
            } label: {
                Text(plan.wholeBook ? "确认整本回退" : "确认撤掉这一步").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(AppTheme.primary).foregroundStyle(AppTheme.onAccent).controlSize(.large)
            .disabled(ledger.readOnlyReason != nil)
        }
        .background(AppTheme.background)
        .foregroundStyle(AppTheme.ink)
        .tint(AppTheme.primary)
        .navigationTitle("确认回退")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        .alert("暂时不能回退", isPresented: .constant(problem != nil)) {
            Button("好") { problem = nil }
        } message: { Text(problem ?? "") }
    }
}

private struct HistoryChanges: View {
    let change: HistoryComparison
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let cards = change.cards
        if cards.isEmpty {
            Text("没有账目变化。").foregroundStyle(AppTheme.muted)
        }
        if cards.count > 4 {
            let added = cards.filter { $0.kind == "新增" }.count
            let removed = cards.filter { $0.kind == "去掉" }.count
            Text("新增 \(added) 项 · 去掉 \(removed) 项 · 改动 \(cards.count - added - removed) 项")
                .font(.subheadline).foregroundStyle(AppTheme.muted)
        }
        ForEach(cards.indices, id: \.self) { index in
            let card = cards[index]
            VStack(alignment: .leading, spacing: Space.md) {
                if cards.count > 4 {
                    DisclosureGroup {
                        details(card)
                    } label: {
                        heading(card)
                    }
                } else {
                    heading(card)
                    details(card)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if index < cards.count - 1 { RowRule(iconSize: 0) }
        }
    }

    private func heading(_ card: HistoryCard) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.sm))
        return layout {
            Text(card.kind)
                .font(.subheadline.bold())
                .foregroundStyle(card.kind == "去掉" ? AppTheme.negative : AppTheme.primary)
            Text(card.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let amount = card.fields.first(where: { $0.name == "金额" }) {
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(amount.new ?? amount.old ?? "").font(.subheadline.monospacedDigit())
            }
        }
    }

    private func details(_ card: HistoryCard) -> some View {
        ForEach(card.fields.indices, id: \.self) { row in
            let field = card.fields[row]
            Divider()
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(field.name).font(.caption).foregroundStyle(AppTheme.muted)
                if let old = field.old, let new = field.new {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("原来　\(old)").foregroundStyle(AppTheme.muted)
                            Image(systemName: "arrow.down").font(.caption).accessibilityHidden(true)
                            Text("现在　\(new)").bold()
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            Text(old).foregroundStyle(AppTheme.muted)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Image(systemName: "arrow.right").font(.caption).accessibilityLabel("改为")
                            Text(new).bold().frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else if let new = field.new {
                    Text(new).bold()
                } else if let old = field.old {
                    Text(old).foregroundStyle(AppTheme.muted)
                }
            }
            .font(.subheadline.monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct HistoryCard {
    struct Field {
        let name: String
        let old: String?
        let new: String?
    }
    let title: String
    let kind: String
    var fields: [Field] = []

    mutating func add(_ name: String, _ old: String?, _ new: String?) {
        guard old != new else { return }
        let prefix = kind != "改动" ? "" : old == nil ? "加了" : new == nil ? "去掉" : ""
        fields.append(.init(name: prefix + name, old: old, new: new))
    }
}

extension HistoryComparison {
    private func pairs<T: Identifiable>(_ a: [T], _ b: [T]) -> [(T?, T?)] {
        let right = Dictionary(b.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let keys = Set(a.map(\.id))
        return a.map { ($0, right[$0.id]) } + b.filter { !keys.contains($0.id) }.map { (nil, $0) }
    }

    var cards: [HistoryCard] {
        var cards: [HistoryCard] = []
        func card<T>(_ a: T?, _ b: T?, _ title: String) -> HistoryCard {
            HistoryCard(title: title, kind: a == nil ? "新增" : b == nil ? "去掉" : "改动")
        }
        let tickets = receiptIDs
        for (a, b) in pairs(before.receipts, after.receipts) {
            guard let ticket = b ?? a, tickets.contains(ticket.id) else { continue }
            var c = card(a, b, ticket.merchantName.shopTitle)
            if let a, let b { c.add("商家", a.merchantName.shopTitle, b.merchantName.shopTitle) }
            c.add("金额", a?.historyAmount, b?.historyAmount)
            c.add("日期", a.map { AppDateFormat.receiptDate($0.date) }, b.map { AppDateFormat.receiptDate($0.date) })
            c.add("付款人", a.map { before.historyName($0.payerPersonId) }, b.map { after.historyName($0.payerPersonId) })
            c.add("分类", a.map { $0.category?.displayName ?? "未分类" }, b.map { $0.category?.displayName ?? "未分类" })
            for (name, key) in [("税费", \Receipt.taxMinor), ("小费", \Receipt.tipMinor), ("优惠", \Receipt.discountMinor)] {
                if (a?[keyPath: key] ?? 0) != 0 || (b?[keyPath: key] ?? 0) != 0 {
                    c.add(name, a.map { Money(minorUnits: $0[keyPath: key], currency: $0.currency).displayString },
                          b.map { Money(minorUnits: $0[keyPath: key], currency: $0.currency).displayString })
                }
            }
            let old = before.receiptItems.filter { $0.receiptId == ticket.id }
            let new = after.receiptItems.filter { $0.receiptId == ticket.id }
            for (x, y) in pairs(old, new) {
                guard let line = y ?? x else { continue }
                let oldCurrency = a?.currency ?? ticket.currency
                let newCurrency = b?.currency ?? ticket.currency
                c.add("商品", x.map { item($0, oldCurrency) }, y.map { item($0, newCurrency) })
                c.add("\(line.name) · 分摊", x.map { split($0, before, oldCurrency) }, y.map { split($0, after, newCurrency) })
            }
            if c.fields.isEmpty { c.add("其他变化", nil, "调整了顺序或小票资料") }
            cards.append(c)
        }
        for (a, b) in pairs(before.settlements, after.settlements) where a != b {
            var c = card(a, b, "结清")
            func who(_ s: Settlement, _ book: LedgerSnapshot) -> String {
                "\(book.historyName(s.fromPersonId)) 付给 \(book.historyName(s.toPersonId))"
            }
            c.add("谁付给谁", a.map { who($0, before) }, b.map { who($0, after) })
            c.add("金额", a.map { Money(minorUnits: $0.amountMinor, currency: $0.currency).displayString },
                  b.map { Money(minorUnits: $0.amountMinor, currency: $0.currency).displayString })
            c.add("日期", a.map { AppDateFormat.civilDay($0.date) }, b.map { AppDateFormat.civilDay($0.date) })
            c.add("备注", a?.note, b?.note)
            cards.append(c)
        }
        for (a, b) in pairs([before.selfPerson] + before.people, [after.selfPerson] + after.people) where a != b {
            var c = card(a, b, "成员")
            c.add("名字", a?.name, b?.name)
            if let a, let b, a.themeColorHex != b.themeColorHex { c.add("主题色", nil, "换了颜色") }
            cards.append(c)
        }
        for id in Set(before.balanceBasis.keys).union(after.balanceBasis.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
            let a = before.balanceBasis[id]
            let b = after.balanceBasis[id]
            guard (a ?? .zero) != (b ?? .zero) else { continue }
            let name = b == nil ? before.historyName(id) : after.historyName(id)
            var c = card(a, b, "\(name) · 期初余额")
            for currency in [Currency.usd, .rmb] {
                c.add(currency == .usd ? "美元" : "人民币",
                      a.map { Money(minorUnits: $0.amount(for: currency), currency: currency).displayString },
                      b.map { Money(minorUnits: $0.amount(for: currency), currency: currency).displayString })
            }
            cards.append(c)
        }
        for (a, b) in pairs(before.recurringBills, after.recurringBills) where a != b {
            var c = card(a, b, "定期账单")
            c.add("名称", a?.displayName, b?.displayName)
            c.add("规则", a.map { recurring($0, before) }, b.map { recurring($0, after) })
            c.add("上次生成", a?.lastGeneratedOccurrence.map(AppDateFormat.civilDay),
                  b?.lastGeneratedOccurrence.map(AppDateFormat.civilDay))
            c.add("备注", a?.note, b?.note)
            cards.append(c)
        }
        for (a, b) in pairs(before.pendingRecurringAmountEntries, after.pendingRecurringAmountEntries) where a != b {
            var c = card(a, b, "待填金额")
            func pending(_ entry: PendingRecurringAmountEntry, _ book: LedgerSnapshot) -> String {
                let bill = book.recurringBills.first { $0.id == entry.billId }
                return "\(bill?.displayName ?? "账单") · \(AppDateFormat.civilDay(entry.occurrence))"
            }
            c.add("账单", a.map { pending($0, before) }, b.map { pending($0, after) })
            cards.append(c)
        }
        for (a, b) in pairs(before.pantryProfiles, after.pantryProfiles) where a != b {
            var c = card(a, b, "商品档案")
            c.add("名称", a?.displayName, b?.displayName)
            c.add("每件重量", a?.unitGrams.map { "\($0) g" }, b?.unitGrams.map { "\($0) g" })
            c.add("密度", a?.gramsPerMilliliter.map { "\($0) g/ml" }, b?.gramsPerMilliliter.map { "\($0) g/ml" })
            c.add("每 100 g 蛋白质", a?.nutrition.map { "\($0.proteinGramsPer100g) g" },
                  b?.nutrition.map { "\($0.proteinGramsPer100g) g" })
            c.add("每 100 g 热量", a?.nutrition?.kcalPer100g.map { "\($0) 千卡" },
                  b?.nutrition?.kcalPer100g.map { "\($0) 千卡" })
            c.add("保存", a?.isPerishableOverride.map { $0 ? "易坏" : "耐放" },
                  b?.isPerishableOverride.map { $0 ? "易坏" : "耐放" })
            cards.append(c)
        }
        for (a, b) in pairs(before.pantryStockRecords, after.pantryStockRecords) where a != b {
            let name = (before.receiptItems + after.receiptItems).first { $0.id == (b ?? a)?.receiptItemId }?.name
            var c = card(a, b, "冰箱 · \(name ?? "库存")")
            c.add("用完日期", a.map { AppDateFormat.civilDay($0.finishedAt) }, b.map { AppDateFormat.civilDay($0.finishedAt) })
            c.add("丢掉", a.map { "\($0.wastedFraction * 100)%" }, b.map { "\($0.wastedFraction * 100)%" })
            cards.append(c)
        }
        for (a, b) in pairs(before.moveHistory?.pending ?? [], after.moveHistory?.pending ?? []) where a != b {
            guard let photo = b ?? a else { continue }
            var c = card(a, b, "待记小票 · \(photo.merchantName.shopTitle)")
            c.add("金额", a.map { Money(minorUnits: $0.totalMinor, currency: $0.currency).displayString },
                  b.map { Money(minorUnits: $0.totalMinor, currency: $0.currency).displayString })
            c.add("日期", a?.dateISO8601, b?.dateISO8601)
            cards.append(c)
        }
        if before.excludedPantryReceiptItemIDs != after.excludedPantryReceiptItemIDs {
            var c = HistoryCard(title: "不放进冰箱的商品", kind: "改动")
            c.add("件数", "\(before.excludedPantryReceiptItemIDs?.count ?? 0)", "\(after.excludedPantryReceiptItemIDs?.count ?? 0)")
            cards.append(c)
        }
        if before.receipts.map(\.id) != after.receipts.map(\.id), tickets.isEmpty {
            cards.append(HistoryCard(title: "账单顺序", kind: "改动"))
        }
        return cards
    }

    private func item(_ line: ReceiptItem, _ currency: Currency) -> String {
        let weight = line.weight.map { " \($0.value)\($0.unit.rawValue)" } ?? ""
        var result = "\(line.name)\(weight) × \(line.quantity)　\(Money(minorUnits: line.amountMinor, currency: currency).displayString)"
        if line.taxMinor != 0 { result += "　税 \(Money(minorUnits: line.taxMinor, currency: currency).displayString)" }
        if line.crvMinor != 0 { result += "　押金 \(Money(minorUnits: line.crvMinor, currency: currency).displayString)" }
        return result
    }

    private func split(_ line: ReceiptItem, _ book: LedgerSnapshot, _ currency: Currency) -> String {
        let rows = book.itemShares.filter { $0.receiptItemId == line.id }
        if rows.isEmpty { return "还没分" }
        return rows.map {
            let amount = Money(minorUnits: $0.amountMinor, currency: currency).displayString
            return "\(book.historyName($0.personId)) \(amount)\($0.isManualOverride ? "（手动）" : "")"
        }.joined(separator: "、")
    }

    private func recurring(_ rule: RecurringBill, _ book: LedgerSnapshot) -> String {
        let amount = rule.amountMinor.map { Money(minorUnits: $0, currency: rule.currency).displayString } ?? "到期填金额"
        let period: String
        switch rule.schedule {
        case let .monthly(every, day): period = "每 \(every) 个月的 \(day) 日"
        }
        let end = rule.endDate.map(AppDateFormat.civilDay) ?? "不限"
        return [period, amount, book.historyName(rule.payerPersonId), rule.category?.displayName ?? "未分类",
                "\(AppDateFormat.civilDay(rule.startDate)) 至 \(end)", rule.isPaused ? "暂停" : "启用"].joined(separator: " · ")
    }
}
