import SwiftUI
import ReceiptSplitterCore
import UniformTypeIdentifiers

struct MoveFile: Identifiable, Sendable {
    let url: URL
    var id: URL { url }
    static var drop: URL { URL.documentsDirectory.appending(path: "搬家包.json") }

    func read() throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    func removeDrop(matching bytes: Data, drop: URL = Self.drop) throws {
        guard url.standardizedFileURL == drop.standardizedFileURL,
              FileManager.default.fileExists(atPath: url.path) else { return }
        guard try read() == bytes else { throw MoveProblem("文件已换过，保留了新文件。") }
        try FileManager.default.removeItem(at: url)
    }
}

struct MoveFlow: View {
    let ledger: LedgerViewModel
    let settings: SettingsViewModel
    var file: MoveFile?
    @Environment(\.dismiss) private var dismiss
    @State private var source: MoveFile?
    @State private var bytes: Data?
    @State private var package: MovePackage?
    @State private var plan: MovePlan?
    @State private var include = Set<UUID>()
    @State private var picking = false
    @State private var working = false
    @State private var completed = false
    @State private var committedStep: HistoryStep?
    @State private var undoPlan: HistoryPlan?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let plan, completed {
                    MoveFinished(ledger: ledger, plan: plan) {
                        guard let committedStep else { error = HistoryProblem.damaged.rawValue; return }
                        do { undoPlan = try ledger.historyPlan(committedStep, wholeBook: false) }
                        catch { self.error = error.localizedDescription }
                    }
                } else if let plan {
                    MovePreview(plan: plan, include: $include)
                } else if !working {
                    MoveInstructions { picking = true }
                }
                if working { ProgressView("正在核对账本…") }
                if source?.url == MoveFile.drop && !completed {
                    Button("不搬了，删除搬家包", role: .destructive) { cleanup(close: true) }
                        .disabled(bytes == nil || working)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.xl)
        }
        .appScreenBackground()
        .navigationTitle(completed ? "搬好了" : plan == nil ? "从旧 App 搬过来" : "核对账本")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let plan, !completed {
                MoveCommitButton(plan: plan) {
                    do {
                        committedStep = try ledger.commitMove(plan)
                        if let currency = UserDefaults.standard.string(forKey: MoveExtras.currencyKey).flatMap(Currency.init(rawValue:)),
                           settings.defaultCurrency != currency { settings.updateDefaultCurrency(currency) }
                        completed = true
                        cleanup(close: false)
                    } catch { self.error = error.localizedDescription }
                }.disabled(working)
            }
        }
        .toolbar {
            if file != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button(completed ? "完成" : "关闭") { dismiss() }
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
            do { load(MoveFile(url: try result.get())) }
            catch { self.error = "没能打开文件，请再选一次。" }
        }
        .onAppear { if let file, source == nil { load(file) } }
        .onChange(of: include) { _, selected in
            guard let plan, let package else { return }
            compare(package, base: plan.base, include: selected)
        }
        .sheet(item: $undoPlan) { preview in
            NavigationStack {
                HistoryConfirmView(ledger: ledger, plan: preview) {
                    undoPlan = nil
                    dismiss()
                }
            }
        }
        .alert("搬家提醒", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func load(_ file: MoveFile) {
        source = file
        working = true
        bytes = nil
        let base = ledger.currentSnapshot
        Task {
            do {
                let data = try await Task.detached { try file.read() }.value
                bytes = data
                let input = try await Task.detached { try MovePackage.read(data) }.value
                package = input
                compare(input, base: base, include: [])
            } catch {
                self.error = error.localizedDescription
                working = false
            }
        }
    }

    private func compare(_ input: MovePackage, base: LedgerSnapshot, include selection: Set<UUID>) {
        working = true
        Task {
            let result = await Task.detached { try MovePlan.make(input, into: base, include: selection) }.result
            guard selection == include else { return }
            do { plan = try result.get() }
            catch { self.error = error.localizedDescription; include = [] }
            working = false
        }
    }

    private func cleanup(close: Bool) {
        guard let source, let bytes else { return }
        Task {
            do {
                try await Task.detached { try source.removeDrop(matching: bytes) }.value
                if close { dismiss() }
            } catch { self.error = "搬家包没有删除，请检查文件。" }
        }
    }
}

struct MoveCommitButton: View {
    let plan: MovePlan
    let commit: () -> Void

    var body: some View {
        Button(action: commit) {
            Text(plan.result == plan.base ? "已经搬过了，完成" : "搬进来").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large)
        .tint(AppTheme.heroTop).foregroundStyle(AppTheme.onHero)
        .padding(Space.lg)
        .background(.regularMaterial)
    }
}

struct MoveInstructions: View {
    let choose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            Label("把旧账带到小鱼", systemImage: "shippingbox.fill").font(.title2.bold())
            step("1. 打开旧 App 的设置", "点「导出账本」。", "square.and.arrow.up")
            step("2. 在分享里选小鱼记账", "也可以先存到「文件」，再用下面的按钮打开。", "folder")
            step("3. 核对后再搬", "同名的朋友会合在一起，可能重复的账由你选。", "person.2")
            Button(action: choose) { Label("选文件", systemImage: "doc").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .tint(AppTheme.heroTop).foregroundStyle(AppTheme.onHero)
        }
        .appCard(padding: Space.xl)
    }

    private func step(_ title: String, _ hint: String, _ icon: String) -> some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: icon).font(.title2).foregroundStyle(AppTheme.primary)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(.headline)
                Text(hint).font(.subheadline).foregroundStyle(AppTheme.muted)
            }
        }
    }
}

private func moveDate(_ date: Date) -> String {
    var style = Date.ISO8601FormatStyle()
    style.timeZone = TimeZone(secondsFromGMT: 0)!
    return date.formatted(style.year().month().day())
}

struct MovePreview: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let plan: MovePlan
    @Binding var include: Set<UUID>

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(plan.count == 0 ? "没有新账要搬" : "要搬 \(plan.count) 笔").font(.title.bold())
                let dates = (plan.added + plan.updated).map(\.date)
                if let first = dates.min(), let last = dates.max() {
                    Text("\(moveDate(first)) 至 \(moveDate(last))").font(.subheadline)
                }
                Text("新增 \(plan.added.count) 笔 · 更新 \(plan.updated.count) 笔 · 已有 \(plan.existing.count) 笔")
                    .font(.footnote).foregroundStyle(AppTheme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).appCard(padding: Space.lg)
            if !plan.possible.isEmpty {
                Text("可能重复，勾选才搬").font(.headline)
                ForEach(plan.possible) { receipt in
                    Toggle(label(receipt), isOn: Binding(get: { include.contains(receipt.id) }, set: { selected in
                        if selected { include.insert(receipt.id) } else { include.remove(receipt.id) }
                    })).toggleStyle(.switch)
                }
            }
            summary("两边不一样，保留本机的", plan.conflicts)
            summary("本机删过，不再搬", plan.deleted)
            summary("已有这些账", plan.existing)
            if !plan.comparisons.isEmpty {
                Text("朋友之间的余额").font(.headline)
                Text("正数是对方欠我，负数是我欠对方。已有的账也算在搬完的余额里。")
                    .font(.footnote).foregroundStyle(AppTheme.muted)
            }
            ForEach(plan.comparisons) { row in
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(row.person.name + (row.match.map { " · 已有 \($0.name)" } ?? " · 新朋友")).font(.headline)
                    if typeSize.isAccessibilitySize {
                        ForEach(Currency.allCases, id: \.rawValue) { c in
                            let before = row.before.amount(for: c)
                            let after = row.after.amount(for: c)
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text("\(c.rawValue) · 旧 App")
                                Text(Money(minorUnits: before, currency: c).displayString)
                                Text("搬完后")
                                Text(Money(minorUnits: after, currency: c).displayString)
                            }
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(before == after ? AppTheme.ink : AppTheme.negative)
                        }
                    } else {
                        Grid(alignment: .trailing, horizontalSpacing: Space.md, verticalSpacing: Space.xs) {
                            GridRow { Text("币种"); Text("旧 App"); Text("搬完后") }.foregroundStyle(AppTheme.muted)
                            ForEach(Currency.allCases, id: \.rawValue) { c in
                                let differs = row.before.amount(for: c) != row.after.amount(for: c)
                                GridRow {
                                    Text(c.rawValue)
                                    Text(Money(minorUnits: row.before.amount(for: c), currency: c).displayString)
                                    Text(Money(minorUnits: row.after.amount(for: c), currency: c).displayString)
                                }.foregroundStyle(differs ? AppTheme.negative : AppTheme.ink)
                            }
                        }.font(.subheadline.monospacedDigit())
                    }
                    if row.before != row.after {
                        Label("余额不一样", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.negative)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).appCard(padding: Space.lg)
            }
            ForEach(Array(plan.notices.enumerated()), id: \.offset) { _, notice in
                Text(notice).font(.footnote).foregroundStyle(AppTheme.muted)
            }
        }
    }

    private func label(_ receipt: Receipt) -> String {
        "\(moveDate(receipt.date)) · \(receipt.merchantName) · \(Money(minorUnits: receipt.rawTotalMinor, currency: receipt.currency).displayString)"
    }

    @ViewBuilder private func summary(_ title: String, _ receipts: [Receipt]) -> some View {
        if !receipts.isEmpty {
            DisclosureGroup("\(title)（\(receipts.count)）") {
                ForEach(receipts) { receipt in Text(label(receipt)).font(.footnote) }
            }
        }
    }
}

struct MoveFinished: View {
    let ledger: LedgerViewModel
    let plan: MovePlan
    let undo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Label("搬好了 \(plan.count) 笔", systemImage: "checkmark.circle.fill")
                .font(.title.bold()).foregroundStyle(AppTheme.primary)
            if plan.base != plan.result {
                Button("撤掉这次搬家", role: .destructive, action: undo).foregroundStyle(AppTheme.negative)
            }
            MoveInbox(ledger: ledger)
        }
    }
}

struct MoveInbox: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let ledger: LedgerViewModel
    @State private var selected: PendingMovePhoto?
    @State private var discard: PendingMovePhoto?

    var body: some View {
        if let pending = ledger.moveHistory?.pending, !pending.isEmpty {
            VStack(alignment: .leading, spacing: Space.lg) {
                Text("还有 \(pending.count) 张小票没入账").font(.headline)
                ForEach(pending) { photo in
                    let row = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.md))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: Space.md))
                    row {
                        let image = ledger.history.moveImages.read(photo).flatMap { UIImage(data: $0) }
                        if let image {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 56, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.compact))
                        }
                        VStack(alignment: .leading, spacing: Space.sm) {
                            if image == nil { Text("图找不到了").foregroundStyle(AppTheme.muted) }
                            Text(photo.merchantName).font(.headline)
                            Text("\(photo.dateISO8601) · \(Money(minorUnits: photo.totalMinor, currency: photo.currency).displayString)")
                                .font(.subheadline).foregroundStyle(AppTheme.muted)
                            let actions = typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.md))
                                : AnyLayout(HStackLayout(spacing: Space.lg))
                            actions {
                                Button(image == nil ? "手动记" : "现在记") { selected = photo }.buttonStyle(.borderedProminent)
                                    .tint(AppTheme.heroTop).foregroundStyle(AppTheme.onHero)
                                Button("不用记了") { discard = photo }.foregroundStyle(AppTheme.muted)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard(padding: Space.md)
                }
            }
            .sheet(item: $selected) { photo in
                NavigationStack { MoveRecognition(ledger: ledger, photo: photo) { selected = nil } }
            }
            .confirmationDialog("不记这张小票了？", isPresented: Binding(get: { discard != nil }, set: { if !$0 { discard = nil } }), presenting: discard) { photo in
                Button("不用记了", role: .destructive) { ledger.dismissMovePhoto(photo.id) }
            }
        }
    }
}

private struct MoveRecognition: View {
    let ledger: LedgerViewModel
    let photo: PendingMovePhoto
    let saved: () -> Void
    @State private var model = RecordViewModel()
    @State private var started = false

    var body: some View {
        Group {
            if let parsed = model.parsedReceipt {
                ReceiptReviewView(viewModel: ReceiptReviewViewModel(parsedReceipt: parsed, ocrLayout: model.lastOCRLayout),
                    ledgerViewModel: ledger, source: .upload, importedID: photo.id,
                    debugOCRLayout: model.lastOCRLayout, debugOCRDiagnostics: model.lastOCRDiagnostics,
                    onReceiptSaved: saved)
            } else if let message = model.errorMessage {
                VStack(spacing: Space.lg) {
                    Text(message)
                    if model.canRetryParse {
                        Button("重新识别") { Task { await model.retryParse() } }
                        Button("自己校对") { model.reviewPhoneOCRManually() }
                    }
                }.padding(Space.lg)
            } else {
                ProgressView(model.processingStatusText ?? "正在识别小票…")
            }
        }
        .task {
            guard !started else { return }
            started = true
            guard let data = ledger.history.moveImages.read(photo), let image = UIImage(data: data) else {
                model.parsedReceipt = ParsedReceipt(merchantName: photo.merchantName, dateISO8601: photo.dateISO8601,
                    currency: photo.currency, items: [], taxMinor: 0, tipMinor: 0, discountMinor: 0,
                    totalMinor: photo.totalMinor, unassignedAmountLines: [])
                return
            }
            model.selectedCurrency = photo.currency
            await model.process(image: image, preferDesktop: false)
        }
    }
}
