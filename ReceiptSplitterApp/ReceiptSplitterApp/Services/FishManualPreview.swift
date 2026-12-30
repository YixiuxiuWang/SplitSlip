import Foundation
import SwiftUI
import ReceiptSplitterCore

@MainActor
struct FishManualPreview: View {
    let ledger: LedgerViewModel
    @EnvironmentObject private var session: FishManualSession
    @EnvironmentObject private var pairing: FishWeChatPairing
    @Environment(\.dismiss) private var dismiss
    @State private var submitting = false
    @State private var reviewID: UUID?

    private var working: Bool { submitting || session.busy }
    private var activeReviewID: UUID? { reviewID == session.review?.id ? reviewID : nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if working {
                        ProgressView(session.decision == .saved ? "手机已保存，正在同步…" : "正在核对…")
                    }
                    if session.decision == .saved, session.phase != .stored {
                        Text("这笔已保存到手机，请勿重复录入。")
                    } else if session.decision == .declined {
                        Text("手机已记下「不要这笔」，没有记账。")
                    }
                    if !working {
                        Text(status).font(.headline)
                        if let hint = session.splitHint {
                            Text(hint)
                            Text("「账本」→「最近账单」旁的「全部」，打开这张票，点右上角滑杆「编辑分账」。勾选分摊人或长按金额补齐，核对后点「保存修改」。")
                            Text(session.stopped == nil
                                 ? "回「录入」→「核对鱼的手记」，核对后若仍未同步，点「手动同步账本」。"
                                 : "回「录入」→「核对鱼的手记」，核对修订版后再决定是否发送。")
                        }
                        if session.stopped == .restored {
                            Text(session.review == nil
                                 ? "这份账本之前已停发。恢复后，手机也不会发送它和相关回执。请先核对并修订手机账本。"
                                 : "旧账本和相关回执已停发。请核对手机上的修订版。")
                        } else if let issue = session.stopped?.issue ?? session.issue,
                                  issue != .invalid || session.splitHint == nil {
                            Text(explanation(issue))
                        }
                        if session.checkedInbox && session.offer == nil {
                            Text("目前没有可收取的手记。")
                        }
                    }
                    if !session.paired || session.issue == .pairing {
                        if let code = pairing.shownCode {
                            Text("请在微信里把配对码发给电脑上的鱼：" + code).textSelection(.enabled)
                        } else if pairing.running {
                            ProgressView("正在检查配对…")
                        }
                        Button("检查配对") { pairing.requestCheck() }
                            .disabled(working || pairing.running)
                    } else if let review = session.review {
                        Button("核对后发送修订的账本") { reviewID = review.id }
                            .disabled(working)
                    } else if session.canSync {
                        Button("手动同步账本") { submit(.sync) }
                            .disabled(working || !session.paired)
                        Button("核对同步并收取一笔手记") { submit(.refresh) }
                            .disabled(working || !session.paired)
                    }
                } footer: {
                    Text("配对后会自动和电脑上的鱼同步完整账本，包括成员、分摊、还款备注、库存和定期账单。照片和识别原文留在手机。文字手记要点保存才会记账。")
                }
                if let offer = session.offer {
                    preview(offer)
                }
            }
            .navigationTitle("鱼的手记")
            .confirmationDialog("已逐笔核对手机和电脑上的鱼的账本？", isPresented: Binding(
                get: { activeReviewID != nil }, set: { if !$0 { reviewID = nil } }
            ), titleVisibility: .visible, presenting: activeReviewID) { token in
                Button("已核对，只发送修订后的手机账本") { submit(.resume(token)) }
                Button("暂不发送", role: .cancel) {}
            } message: { _ in
                Text("旧账本、相关回执和中途的改动会保留在手机，不会再发送。请确认现在的手机账本是你选定的版本。")
            }
            .toolbar {
                Button("关闭") { dismiss() }.disabled(working)
            }
            .interactiveDismissDisabled(working)
        }
    }

    private var status: String {
        if !session.paired { return "当前未配对。请打开电脑上的鱼，在微信里按提示完成配对。" }
        switch session.phase {
        case .unconfirmed:
            return session.offer == nil ? "同步情况未确认" : "手记未确认，尚未记账"
        case .stored:
            return "手机账本已保存，电脑同步尚未确认。"
        case .needsReview:
            return "同步待核对"
        case .synced:
            if let adoption = session.lastAdoption {
                return "账本已同步，共 \(adoption.records) 笔。"
            }
            return "账本已同步。"
        }
    }

    private func explanation(_ issue: FishDraftIssue) -> String {
        switch issue {
        case .pairing:
            return "请检查与电脑上的鱼的配对。之前没有核对完的记录要在原配对下处理。"
        case .confirmation:
            return "请先在电脑上的鱼核对两本账的差异，再点手动同步查看结果。"
        case .older:
            return "电脑上的鱼已有更新的账本，旧账本已停发。请核对并修订手机账本，或重新配对。"
        case .declined:
            return "电脑上的鱼保留了原账，这份账本和相关回执已停发。请先核对两边的记录，再修订手机账本。"
        case .notPersisted:
            return "手机账本尚未核实。请重新打开 SplitSlip 鱼，核对手机记录后再同步，不要重记。"
        case .changed:
            return "手记或账本有变化，请重新核对。"
        case .conflict, .alreadyRecorded:
            return "手记或账本有变化，请核对手机记录和电脑上的鱼的待记账。"
        case .noUsableEntry, .invalid:
            return "账目内容有出入，请先核对成员、金额和电脑上的鱼的待记账。"
        case .unsupported, .invalidResponse:
            return "没有收到能核实的回复，请检查电脑版本后重新同步。"
        case .unreachable:
            return "请检查网络和电脑，再点手动同步。"
        case .busy:
            return "还有一笔正在处理。"
        }
    }

    @ViewBuilder
    private func preview(_ offer: FishManualSession.Offer) -> some View {
        let graph = offer.graph
        let receipt = graph.receipt
        Section("核对这笔手记") {
            if offer.skipped > 0 { Text("前面有无法核实的手记，已跳过。") }
            LabeledContent("日期", value: offer.draft.receipt.dateISO8601)
            LabeledContent("项目", value: receipt.merchantName)
            LabeledContent("总额", value: money(receipt.rawTotalMinor, receipt.currency))
            LabeledContent("付款人", value: graph.names[receipt.payerPersonId] ?? "未核实")
        }
        Section("每人承担") {
            ForEach(graph.shares, id: \.personId) { share in
                LabeledContent(graph.names[share.personId] ?? "未核实",
                               value: money(share.amountMinor, receipt.currency))
            }
        }
        Section {
            Button("保存到手机并同步") { submit(.save(offer.id)) }
            Button("不要这笔", role: .destructive) { submit(.decline(offer.id)) }
        } footer: {
            Text("关闭可以稍后再核对。选「不要这笔」后不会再收取这笔手记。")
        }
        .disabled(working || !session.paired)
    }

    private func money(_ amount: Int, _ currency: ReceiptSplitterCore.Currency) -> String {
        currency.rawValue + " " + String(amount / 100) + String(format: ".%02d", amount % 100)
    }

    private func submit(_ action: FishManualSession.Action) {
        guard !working else { return }
        submitting = true
        Task { @MainActor in
            defer { submitting = false }
            // The app-owned session keeps the result and durable retries even
            // if the scene is dismissed during a request.
            try? await session.run(action, on: ledger)
        }
    }
}
