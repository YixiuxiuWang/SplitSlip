import Foundation
@testable import ReceiptSplitterCore

/// 长城超市同一张票的三份真实 OCR dump，固化成 Core 回归 fixture。
///
/// 源文件（只读，未改动）：
/// - `ocr-GreatWallSupermarker-1788299365.txt` → `file1`
/// - `ocr-GreatWallSupermarket-1788299511.txt` → `file2`
/// - `ocr-Great-Wall-SUPERMARKET-1788308871.txt` → `file3`
///
/// `composedRows` / `parsed` 从 dump 的 COMPOSED ROWS 与 PARSED RECEIPT 段
/// 原样照抄，包括 OCR 错别字（"Itei Lount: 15"、"S0.10"、"$B.05"、"5Ø0ML" 等）。
/// 不要把这些「修」干净——fixture 的价值就在于它是脏的。
///
/// ## sourceLine 是重建，不是记录
///
/// dump 的 PARSED RECEIPT 段没有逐 item 记录 `sourceLine`，所以本 fixture
/// **无法百分百复现 DeepSeek 的原始输出**。下面的 `sourceLine` 是按「金额匹配」
/// 重建的：每个 item 取 `composedRows` 里金额与 `amountMinor` 相同的那一行原文
/// （例如 amountMinor=451 → `"CHIN KONG CHOY $4.51 F"`）。
///
/// `ParsedReceiptNormalizer.nearestItemIndex` 要求 `sourceLine` 与 composed row
/// **逐字相等**，抄错一个字 CRV 恢复链就会静默失效。
///
/// 金额撞车与无法按金额匹配的处理：
/// - file1 `$1.50` 出现两行，原文完全相同，按 item 顺序各抄一次（同一字符串）。
/// - file2 `$1.50` 出现两行且原文不同（一行无 `F`、一行有 `F`），按 composed 出现顺序
///   配给两个 KSF item。
/// - file2 崂山可乐 `amountMinor=310` 且 `crvMinor=16`：composed 里没有 `$3.10`，
///   这是 post-normalize 把 CRV 折进单价后的结果。sourceLine 按
///   `amountMinor - crvMinor = 294` 落到 `"LAOSHAN COLA 5Ø0ML $2.94 FT"`。
/// - file2 菠菜 `amountMinor=0`：该行没有金额，sourceLine 取名-only 行 `"SPINACH"`。
/// - file3 的 KSF / UNIF 三项已折入 10/10/20 CRV，sourceLine 按折入前的
///   150/150/600 金额匹配。崂山可乐 `amountMinor=309` 但 dump 的 `crvMinor=0`，
///   composed 里没有 `$3.09`；按唯一商品行金额 294 落到
///   `"LAOSHAN COLA 500ML $2.94 Fl"`，不擅自修改 dump 里的 CRV tag。
struct GreatWallReceiptFixture: Equatable, Sendable {
    let composedRows: [String]
    let parsed: ParsedReceipt
    let groundTruth: GreatWallReceiptGroundTruth
}

/// 看着照片抄的票面真值。三张照片是同一张票，所以三个 fixture 共用这份。
/// dump 里没有这些数字。
struct GreatWallReceiptGroundTruth: Equatable, Sendable {
    /// 行价（按票面顺序，单位分）。饮料行价不含单独印出的 CRV。
    let itemAmountMinors: [Int]
    /// 对应行的 CRV（非饮料为 0），单位分。
    let crvMinors: [Int]
    /// 对应行是否应税。只有崂山可乐票面标 FT。
    let isTaxable: [Bool]
    /// 票面 Item Count（件数合计，含数量>1 的行）。
    let itemCount: Int
    let subtotalMinor: Int
    let taxMinor: Int
    let totalMinor: Int
    let paymentMinor: Int
    let cashChangeMinor: Int
    let youSavedMinor: Int
    /// 四个折扣行 -49/-49/-196/-153 合计 447，等于 You Saved，且一分钱都没从
    /// Total 里减——它们是「已含在行价里」的省钱提示，不是应扣折扣。
    let discountMinor: Int
}

enum GreatWallReceiptFixtures {
    /// 三份 dump 是同一张票，groundTruth 相同。
    ///
    /// 自检：6527 = 各行价之和（含 4 笔 CRV 共 55）；6527 + 29 = 6556 = Total。
    static let groundTruth = GreatWallReceiptGroundTruth(
        itemAmountMinors: [451, 1292, 2469, 198, 269, 599, 150, 150, 600, 294],
        crvMinors: [0, 0, 0, 0, 0, 0, 10, 10, 20, 15],
        isTaxable: [false, false, false, false, false, false, false, false, false, true],
        itemCount: 15,
        subtotalMinor: 6527,
        taxMinor: 29,
        totalMinor: 6556,
        paymentMinor: 6556,
        cashChangeMinor: 0,
        youSavedMinor: 447,
        discountMinor: 0
    )

    /// `ocr-GreatWallSupermarker-1788299365.txt`（切片扫描，merchant 字段带 OCR 错字）。
    static let file1 = GreatWallReceiptFixture(
        composedRows: [
            "GreatWallSupermarker",
            "ХФФ215",
            "Great Wall SUPERMARKET",
            "18475 Colima Rd",
            "Rowland Hoights,CA 91748",
            "(626)854-2900",
            "Station 06 295224427659",
            "08/30/2026 19:53:55",
            "Cashier # 1071",
            "2.67 ib @ $1.69/1b Tare0.01",
            "CHIN KONG CHOY $4.51 F",
            "PIG NYDR LOIN ROAST $12,92",
            "BONELESS",
            "BEEF BANANA SHANK $24.69 F",
            "14Ne",
            "SPINACH $1.98 F",
            "CUIHONG BBQ POWER SPICY FLV 1 $2.69 F",
            "#240H*F11002",
            "GM BACKWHEAT NOODLE 3LB $5.99 F",
            "1 @ 2/$3.00",
            "KSF ICE BLACK TEA DRINK LEMON $1.50 F",
            "REM0N00**",
            "Qty Spl Disc. -S0.49",
            "S0.10 CRV $0.10 F",
            "1 @ 2/$3.00",
            "KSF ICE BLACK TEA DRINK LEMON $1.50 F",
            "Oty Spl Disc. -$0,49",
            "$9.10 CRV $0.10",
            "4 @ 2/$3.90",
            "UNIF ASSAM JASMINE MILK GREEN $6.00 F",
            "i Ke307520006050030",
            "Qty Spl Disc. -$1.96",
            "$0.85 sach",
            "$B.05 CRV $0.20 F",
            "3 jд $1.49 each",
            "LAOSHAN COLA 500ML $2.94",
            "M9 L1 55008/1",
            "DIsc. -$1.53",
            "3 f S0,95 each $8.15",
            "S0.05 CRV",
            "Itei Lount: 15",
            "Subtotal:",
            "Tax:",
            "Total: $65.56",
            "Payent : 56, 00",
            "Lashi Changs: $8.80",
            "DEBIT SALE",
            "VISA **X1AXL412**0388",
            "ENTRY RETHOD: CONTACTLESS",
            "AUTH CODE: 128713",
            "AMOUNT: $65.56",
        ],
        parsed: ParsedReceipt(
            merchantName: "GreatWallSupermarker",
            dateISO8601: "2026-08-30",
            currency: .usd,
            items: [
                item("金港菜", 451, sourceLine: "CHIN KONG CHOY $4.51 F"),
                item("猪里脊烤肉", 1292, sourceLine: "PIG NYDR LOIN ROAST $12,92"),
                item("牛香蕉腱", 2469, sourceLine: "BEEF BANANA SHANK $24.69 F"),
                item("菠菜", 198, sourceLine: "SPINACH $1.98 F"),
                item("翠宏烧烤辣味调料1", 269, sourceLine: "CUIHONG BBQ POWER SPICY FLV 1 $2.69 F"),
                item("GM荞麦面3磅", 599, sourceLine: "GM BACKWHEAT NOODLE 3LB $5.99 F"),
                // $1.50 撞车：两行原文相同，按 item 顺序各抄一次。
                item("KSF冰红茶柠檬味", 150, sourceLine: "KSF ICE BLACK TEA DRINK LEMON $1.50 F"),
                item("KSF冰红茶柠檬味", 150, sourceLine: "KSF ICE BLACK TEA DRINK LEMON $1.50 F"),
                item("统一阿萨姆茉莉奶绿", 600, sourceLine: "UNIF ASSAM JASMINE MILK GREEN $6.00 F"),
                item("崂山可乐500毫升", 294, sourceLine: "LAOSHAN COLA 500ML $2.94"),
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 600,
            totalMinor: 6556,
            unassignedAmountLines: [
                "2.67 ib @ $1.69/1b Tare0.01",
                "23| Qty Spl Disc. -S0.49",
                "24| S0.10 CRV $0.10 F",
                "27| Oty Spl Disc. -$0,49",
                "28| $9.10 CRV $0.10",
                "31| i Ke307520006050030",
                "32| Qty Spl Disc. -$1.96",
                "33| $0.85 sach",
                "34| $B.05 CRV $0.20 F",
                "35| 3 jд $1.49 each",
                "37| M9 L1 55008/1",
                "38| DIsc. -$1.53",
                "疑似误判为小费的金额 $0.15",
            ],
            taxRateBasisPoints: 0,
            taxableBaseMinor: 0
        ),
        groundTruth: groundTruth
    )

    /// `ocr-GreatWallSupermarket-1788299511.txt`（整页扫描）。
    static let file2 = GreatWallReceiptFixture(
        composedRows: [
            "GreatWallSupermarket",
            "Great Wall SUPERMARKET",
            "18475 Colima Rd",
            "Rovland Heights,CA 91748",
            "(626)854-2900",
            "Station 06 295224427659",
            "08/30/2026 19:53:55",
            "Cashier # 1071",
            "2.67 1b ฿ $1.69/Ib Tare0.01",
            "CHIN KONG CHOY $4.57",
            "MiL4",
            "PIG LOIN ROAST BONELESS $12.92",
            "BEEF BANANA SHARK $24,69",
            "14-12 $1.98",
            "SPINACH",
            "CUIHONG BBQ POMER SPICY FLV 1 $2.69 F",
            "$27*B014/6*11009",
            "G M BACKWHEAT NOODLE 3LB $5.99 F",
            "1 @ 2/$3.00",
            "KSF ICE BLACK TEA DRINK LEMON $1.50",
            "1R3ne00000/6*1*",
            "Qty Spl Disc. -S0.49",
            "S0.10 CRV $0.10 F",
            "1 @ 2/$3.00",
            "KSF ICE BLACK TEA DRINK LEMON $1.50 F",
            "M0M#200ZLAT",
            "Oty Spl Disc. -$0.49",
            "S0.10 CRV $0.10",
            "4 g 2/$3.00",
            "UNIF ASSAM JASMINE MILK GREEN $6.00 F",
            "* К120*3043605007",
            "Qty Spl Disc. -$1.96",
            "4 ( $0.05 each",
            "$0.05 CRV $0.20 F",
            "3 ( $1.49 each",
            "LAOSHAN COLA 5Ø0ML $2.94 FT",
            "Disc. -$1.53",
            "3 0 $0.05 each",
            "$0.05 CRV $0.16 F",
            "Item Count: 15",
            "Subtotal: $65.27",
            "Tax: $0.29",
            "Total: $65.56",
            "Payment: $65,50",
            "Cash Change: $0.00",
            "You Saved: $4.47",
            "DEBIT SALE",
            "VISA *********A**0888",
            "ENIRY METHOD: CONTACTLESS",
            "AUTH CODE: 128713",
            "AMOUNT: $65.56 !",
        ],
        parsed: ParsedReceipt(
            merchantName: "GreatWallSupermarket",
            dateISO8601: "2026-08-30",
            currency: .usd,
            items: [
                item("金港菜", 457, sourceLine: "CHIN KONG CHOY $4.57"),
                item("无骨猪里脊烤肉", 1292, sourceLine: "PIG LOIN ROAST BONELESS $12.92"),
                item("牛肉香蕉鲨", 2469, sourceLine: "BEEF BANANA SHARK $24,69"),
                item("14-12", 198, sourceLine: "14-12 $1.98"),
                // amountMinor=0：composed 里这行没有金额。
                item("菠菜", 0, sourceLine: "SPINACH"),
                item("翠宏烧烤味香辣调料", 269, sourceLine: "CUIHONG BBQ POMER SPICY FLV 1 $2.69 F"),
                item("G M 荞麦面 3磅", 599, sourceLine: "G M BACKWHEAT NOODLE 3LB $5.99 F"),
                // $1.50 撞车：两行原文不同，按 composed 出现顺序配对。
                item("KSF冰红茶柠檬味", 150, sourceLine: "KSF ICE BLACK TEA DRINK LEMON $1.50"),
                item("KSF冰红茶柠檬味", 150, sourceLine: "KSF ICE BLACK TEA DRINK LEMON $1.50 F"),
                item("统一阿萨姆茉莉奶绿", 600, sourceLine: "UNIF ASSAM JASMINE MILK GREEN $6.00 F"),
                // 310 是 294+16 CRV 折入后的单价；sourceLine 按 294 落到可乐行。
                item("崂山可乐500毫升", 310, sourceLine: "LAOSHAN COLA 5Ø0ML $2.94 FT", isTaxable: true, crvMinor: 16),
            ],
            taxMinor: 29,
            tipMinor: 0,
            discountMinor: 600,
            totalMinor: 6556,
            unassignedAmountLines: [
                "2.67 1b ฿ $1.69/Ib Tare0.01",
                "MiL4",
                "14-12 $1.98",
                "$27*B014/6*11009",
                "1 @ 2/$3.00",
                "1R3ne00000/6*1*",
                "1 @ 2/$3.00",
                "M0M#200ZLAT",
                "疑似误判为小费的金额 $0.10",
            ],
            taxRateBasisPoints: 0,
            taxableBaseMinor: 0
        ),
        groundTruth: groundTruth
    )

    /// `ocr-Great-Wall-SUPERMARKET-1788308871.txt`（透视矫正后的纵向重叠切片）。
    static let file3 = GreatWallReceiptFixture(
        composedRows: [
            "GreutWalSupernorket",
            "Great. Wall SUPERMARKET",
            "18475 Colima Rd",
            "Rosland Hoights, CA 91748",
            "(626)854-2908",
            "Station 06 295224427659",
            "08/30/2026 19:53:55",
            "1071",
            "2.67 1b @ $1.69/1b Tared.07",
            "CHIN KONG CHOY $4.51",
            "FiLR",
            "PIG LOIN ROAST BONELESS $12,92",
            "BEEF BANANA SHANK $24.69 7",
            "14л8 $1.98 F",
            "SPINACH",
            "CUIHONG BBO POWER SPICY FLV 1 $2.69",
            "Ф2009*9100%",
            "G M BACKNHEAT NOODLE 3LB $5.99 г",
            "HE t 3 4i318",
            "1 @ 2/$3.00",
            "KSF ICE BLACK TEA DRINK LEMON $1.50 F",
            "R00000*1*",
            "Oty Spi Disc. -50.49",
            "$0.10 CRV $0.10 F",
            "1 @2/$3.00",
            "KSF ICE BLACK TEA DRINK LEMON $1.50",
            "B3000R00КL41",
            "Oty Spl Disc. -$0.49",
            "$9.10 CRV $0.10 F",
            "4 @ 2|$3.00",
            "UNIF ASSAM JASMINE MILK GREEN $6.00 F",
            "*d p62 *200AR500 #0/1",
            "qLy -$1.96",
            "S0.05 each",
            "$0.05 CRV $0.20",
            "3 (g $1.49 each",
            "LAOSHAN COLA 500ML $2.94 Fl",
            "M1L#Tx50041",
            "D1S0. -$1.53",
            "3 д $0.05 each",
            "$0.05 CRV $0.16 F",
            "Item Count: 15",
            "Subtotal: $65.41",
            "Tax: $0.29",
            "Total: $65.56",
            "Payment: $65,5a",
            "Cash Change: $0.00",
            "You Saved: $4.47",
            "DEBIT SALE",
            "VISA ************0888",
            "ENTRY METHOD: CONTACTLESS",
            "AUTH CODE: 128713",
            "AMOUNT: $66.56",
            "Thank You",
            "Store merchandise can only be returned",
            "or exchanged in the same store where",
            "nnr cvrhanga",
        ],
        parsed: ParsedReceipt(
            merchantName: "Great. Wall SUPERMARKET",
            dateISO8601: "2026-08-30",
            currency: .usd,
            items: [
                item("金港菜", 451, sourceLine: "CHIN KONG CHOY $4.51"),
                item("无骨猪里脊烤肉", 1292, sourceLine: "PIG LOIN ROAST BONELESS $12,92"),
                item("牛香蕉腱", 2469, sourceLine: "BEEF BANANA SHANK $24.69 7"),
                item("菠菜", 198, sourceLine: "14л8 $1.98 F"),
                item("翠宏烧烤味辣粉", 269, sourceLine: "CUIHONG BBO POWER SPICY FLV 1 $2.69"),
                item("GM 背部热敷面 3磅", 599, sourceLine: "G M BACKNHEAT NOODLE 3LB $5.99 г"),
                item("KSF冰红茶柠檬味", 160, sourceLine: "KSF ICE BLACK TEA DRINK LEMON $1.50 F", crvMinor: 10),
                item("KSF冰红茶柠檬味", 160, sourceLine: "KSF ICE BLACK TEA DRINK LEMON $1.50", crvMinor: 10),
                item("统一阿萨姆茉莉奶绿", 620, sourceLine: "UNIF ASSAM JASMINE MILK GREEN $6.00 F", crvMinor: 20),
                item("崂山可乐500毫升", 309, sourceLine: "LAOSHAN COLA 500ML $2.94 Fl"),
            ],
            taxMinor: 29,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 6656,
            unassignedAmountLines: [
                "2.67 1b @ $1.69/1b Tared.07",
                "14л8 $1.98 F",
                "23| Oty Spi Disc. -50.49",
                "24| $0.10 CRV $0.10 F",
                "25| 1 @2/$3.00",
                "27| B3000R00КL41",
                "28| Oty Spl Disc. -$0.49",
                "29| $9.10 CRV $0.10 F",
                "30| 4 @ 2|$3.00",
                "32| *d p62 *200AR500 #0/1",
                "33| qLy -$1.96",
                "34| S0.05 each",
                "35| $0.05 CRV $0.20",
                "36| 3 (g $1.49 each",
                "38| M1L#Tx50041",
                "疑似误判为小费的金额 $0.46",
            ],
            taxRateBasisPoints: 0,
            taxableBaseMinor: 0
        ),
        groundTruth: groundTruth
    )

    private static func item(
        _ name: String,
        _ amountMinor: Int,
        sourceLine: String,
        isTaxable: Bool = false,
        taxMinor: Int = 0,
        crvMinor: Int = 0
    ) -> ParsedReceiptItem {
        ParsedReceiptItem(
            name: name,
            quantity: 1,
            amountMinor: amountMinor,
            sourceLine: sourceLine,
            isTaxable: isTaxable,
            taxMinor: taxMinor,
            crvMinor: crvMinor
        )
    }
}
