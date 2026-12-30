import SwiftUI
import UIKit
import ReceiptSplitterCore

enum FishCopy {
    static let pair = "在微信里对鱼说「配对手机」，再把这里的数字发给她"
    static func arrivals(_ count: Int) -> String? {
        count > 0 ? "鱼记的 \(count) 笔已收进账本" : nil
    }
    static func edit(_ original: FishGraph?, current: FishGraph?) -> String? {
        original != nil && original == current ? nil : "这笔刚在微信里改过，请重新打开"
    }
    static func sync(_ waiting: FishManualSession.Waiting?, _ issue: FishDraftIssue?,
                     aligned: String? = nil, split: String? = nil, failure: Int? = nil, current: Bool = true) -> String {
        if issue == .busy { return "正在对账…" }
        let last = aligned.map { "\n上次对齐：" + $0 } ?? ""
        let retry = "没连上电脑。手机和电脑在同一个 Wi-Fi 时会自己收" + last
        switch waiting {
        case .unpaired: return issue == .permission ? "请在微信里让鱼检查这台手机的记账权限" : pair
        case .weChat: return issue == .changed ? "有笔账没对上，请在微信里找鱼核对" : "请在微信里回复鱼的核对消息"
        case .resend: return issue == .older ? "鱼有更新的账，请先核对手机这本" : "想恢复原账，去「版本记录」退回。想用手机这本，就重新发。"
        case .offline: return retry
        case nil:
            switch issue {
            case .unsupported: return "请在微信里让鱼检查记账功能"
            case .invalid:
                if let split { return split + "请到账本补齐分摊" }
                if failure == 413 { return "账本太大，请先导出备份，再检查有没有重复的账" }
                if failure == 415 { return "账本格式不支持，请更新小鱼记账" }
                return "请到账本核对金额和分摊，改好后会自动同步"
            case .notPersisted: return "请先核对账本，未入账的小票请重新拍照或发送"
            case nil:
                guard let aligned else { return "还没对过账，连上电脑就会自己对" }
                return current ? "都对齐了，" + aligned : "有新改动，一会儿会自己对齐" + last
            case .unreachable: return retry
            default: return "还没对齐，会自己再试" + last
            }
        }
    }
}

struct FishPairingHint: View {
    @EnvironmentObject private var pairing: FishWeChatPairing
    @EnvironmentObject private var session: FishManualSession
    var body: some View {
        if session.waiting == .unpaired && session.issue != .permission {
            VStack(alignment: .leading) {
                Text(FishCopy.pair).font(.footnote).foregroundStyle(AppTheme.muted)
                if let code = pairing.shownCode {
                    Button { UIPasteboard.general.string = code.filter(\.isNumber) } label: {
                        Label(code, systemImage: "doc.on.doc").font(.title2).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityHint("复制配对数字")
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct FishSyncView: View {
    let ledger: LedgerViewModel
    @EnvironmentObject private var session: FishManualSession

    private var aligned: String? {
        guard let time = session.lastAligned else { return nil }
        let format = DateFormatter()
        format.dateFormat = Calendar.current.isDateInToday(time) ? "'今天' HH:mm" : "yyyy年M月d日 HH:mm"
        return format.string(from: time)
    }

    var body: some View {
        Form {
            Section {
                FishFigure(pose: .call, width: 108)
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(LedgerBackup.mismatches(ledger.currentSnapshot), id: \.receipt.id) { issue in
                NavigationLink {
                    ReceiptDetailView(receipt: issue.receipt, viewModel: ledger)
                } label: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("\(issue.receipt.merchantName) · \(issue.receipt.date.formatted(date: .numeric, time: .omitted))")
                        Text("总额和明细差 \(Money(minorUnits: abs(issue.difference), currency: issue.receipt.currency).displayString)，点开修改")
                            .foregroundStyle(AppTheme.negative)
                    }
                }
            }
            if !session.busy && session.waiting == .unpaired && session.issue != .permission {
                FishPairingHint()
            } else {
                let message = FishCopy.sync(session.waiting, session.busy ? .busy : session.issue, aligned: aligned,
                                            split: session.splitHint, failure: session.bookFailure, current: session.phase == .synced)
                Text(message).fixedSize(horizontal: false, vertical: true)
                if session.waiting == .resend {
                    Button { Task { try? await session.run(.resume, on: ledger) } } label: {
                        Text("以手机这本为准，重新发").fixedSize(horizontal: false, vertical: true)
                    }.disabled(session.busy)
                }
            }
        }.scrollContentBackground(.hidden).appScreenBackground().navigationTitle("跟鱼同步").glassTabBarClearance()
    }
}

struct FishArrivals: View {
    let ledger: LedgerViewModel
    @EnvironmentObject private var session: FishManualSession

    var body: some View {
        List(session.recent) { item in
            NavigationLink {
                destination(item)
            } label: {
                VStack(alignment: .leading) {
                    Text(item.name)
                    Text(item.action + " · " + item.amount)
                    Text(item.receivedAt.formatted(date: .abbreviated, time: .shortened) + " 收到")
                        .font(.footnote).foregroundStyle(AppTheme.muted)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }.navigationTitle("鱼最近记的账").navigationBarTitleDisplayMode(.inline).glassTabBarClearance()
    }

    @ViewBuilder private func destination(_ item: FishArrival) -> some View {
        if item.kind == .settle, let payment = ledger.settlements.first(where: { $0.id == item.id }) {
            let outgoing = payment.fromPersonId == ledger.selfPerson.id
            let person = outgoing ? payment.toPersonId : payment.fromPersonId
            let name = ledger.people.first(where: { $0.id == person })?.name ?? item.name
            Form {
                Text(outgoing ? "我还给" + name : name + "还给我")
                Text(Money(minorUnits: payment.amountMinor, currency: payment.currency).displayString)
                Text(payment.date, style: .date)
            }.navigationTitle("还款详情").glassTabBarClearance()
        } else if item.kind == .add || item.kind == .edit,
                  let target = item.kind == .add ? item.id : item.targetID,
                  let receipt = ledger.receipts.first(where: { $0.id == target }) {
            ReceiptDetailView(receipt: receipt, viewModel: ledger)
        } else {
            Form {
                Text(item.name + " · " + item.amount)
                Text(item.kind == .delete ? "这笔账已删除" : "当前账本里找不到这笔账")
            }.navigationTitle("账单详情").glassTabBarClearance()
        }
    }
}

extension FishArrival {
    var amount: String { Money(minorUnits: amountMinor, currency: currency).displayString }
    var action: String {
        switch kind {
        case .add: "记账"
        case .edit: "修改"
        case .delete: "删除"
        case .settle: "还款"
        }
    }
}
