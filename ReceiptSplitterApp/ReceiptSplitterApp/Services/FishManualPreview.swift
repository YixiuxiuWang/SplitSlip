import SwiftUI

@MainActor
struct FishManualPreview: View {
    let ledger: LedgerViewModel
    @EnvironmentObject private var session: FishManualSession
    @EnvironmentObject private var pairing: FishWeChatPairing

    var body: some View {
        NavigationStack {
            Form {
                if let time = session.lastAligned { LabeledContent("上次对齐", value: time.formatted()) }
                switch session.waiting {
                case .unpaired:
                    if session.issue == .permission { Text("请在微信里让鱼检查这台手机的记账权限。") }
                    else { Button("在微信里说「配对手机」，再点这里检查") { pairing.requestCheck() } }
                case .weChat: Text("请在微信里回复鱼的核对消息。")
                case .resend:
                    Button("以手机这本为准，重新发") { Task { try? await session.run(.resume, on: ledger) } }
                        .disabled(session.busy)
                case .offline: Text("暂时连不上电脑，稍后自动再试。")
                case nil:
                    if let hint = session.splitHint { Text(hint) }
                    else if session.issue == .unsupported { Text("请让鱼检查电脑端是否已开启记账。") }
                    else if session.issue == .invalid { Text("请检查账本大小和分摊，修改后会自动重试。") }
                    else if session.issue != nil { Text("请在微信里和鱼核对这本账。") }
                    else { Text(session.busy ? "正在同步…" : "已配对") }
                }
            }
            .navigationTitle("跟鱼同步")
        }
    }
}
